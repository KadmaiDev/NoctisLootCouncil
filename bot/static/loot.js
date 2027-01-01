// The loot page. It asks the bot for the list (api/items) and draws it; every row is built with
// createElement and textContent, never from markup, so nothing an item or a person is called can
// become part of the page.
(function () {
  "use strict";

  var SLOTS = ["Head", "Neck", "Shoulder", "Back", "Chest", "Wrist", "Hands", "Waist", "Legs", "Feet", "Finger",
    "Trinket", "Main hand", "One-hand", "Two-hand", "Off hand", "Held in off hand", "Ranged", "Relic"];
  var TRASH = "Trash";  // the boss of an item that drops from trash
  var KEPT = "noctis.loot";  // what this browser remembers: the class, the spec, the order, the spoiler switch
  var LEADS = {
    items: "Every item on the guild's list. Suggest the ones you think the loot council should decide; the rest are rolled for.",
    vote: "Undecided items you haven't voted on, the most suggested first.",
    seen: "Epics other players' games have seen that aren't on our list. Add the ones from our raids and leave the rest off."
  };

  var S = {
    data: null, tab: "items", open: {}, target: null, busy: false,
    session: 0,  // goes up when someone is signed out: answers to what was asked before that are dropped
    f: { q: "", raid: "", boss: "", slot: "", type: "", cls: "", spec: "", lighter: false, status: {}, mine: false, sort: "boss" },
    spoilers: false
  };

  function $(id) { return document.getElementById(id); }

  function el(tag, cls, text) {
    var node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text !== undefined && text !== null) node.textContent = text;
    return node;
  }

  function plural(n, one, many) { return n + " " + (n === 1 ? one : (many || one + "s")); }

  // ---- what this browser remembers ------------------------------------------

  function recall() {
    try {
      var kept = JSON.parse(localStorage.getItem(KEPT) || "{}");
      if (typeof kept.cls === "string") S.f.cls = kept.cls;
      if (typeof kept.spec === "string") S.f.spec = kept.spec;
      S.f.lighter = kept.lighter === true;
      if (typeof kept.sort === "string") S.f.sort = kept.sort;
      S.spoilers = kept.spoilers === true;
    } catch (e) { /* a browser that keeps nothing still works */ }
  }

  function remember() {
    try {
      localStorage.setItem(KEPT, JSON.stringify({ cls: S.f.cls, spec: S.f.spec, lighter: S.f.lighter, sort: S.f.sort, spoilers: S.spoilers }));
    } catch (e) { /* as above */ }
  }

  // ---- talking to the bot -----------------------------------------------------

  function api(path, body) {
    var options = { credentials: "same-origin", cache: "no-store" };
    if (body !== undefined) {
      options.method = "POST";
      options.headers = { "Content-Type": "application/json" };
      options.body = JSON.stringify(body);
    }
    var session = S.session;
    return fetch("api/" + path, options).then(function (r) {
      return r.json().catch(function () { return {}; }).then(function (json) {
        if (session !== S.session) throw new Error("signed out");
        if (r.status === 401) { signedOut(); throw new Error("signed out"); }
        if (!r.ok) throw new Error(json.error || "That didn't work (" + r.status + ").");
        return json;
      });
    });
  }

  function toast(text, bad) {
    var t = $("toast");
    t.textContent = text;
    t.className = "toast" + (bad ? " bad" : "");
    t.hidden = false;
    clearTimeout(toast.timer);
    toast.timer = setTimeout(function () { t.hidden = true; }, bad ? 6000 : 2500);
  }

  var SIGNIN = {
    denied: "You're signed in to Discord, but this page is for Noctis raiders. If you've just been given your role, try again.",
    cancelled: "Discord didn't sign you in. Try again when you're ready.",
    failed: "That sign-in didn't go through. Try again.",
    later: "Discord isn't answering just now. Try again in a minute."
  };

  // Why the last sign-in didn't let anyone in (?signin=...), read before the address is tidied.
  var turnedAway = (/[?&]signin=([a-z]+)/.exec(location.search) || [])[1];

  // Nothing of what the last person was shown stays: not in the page, and not to be drawn again.
  function forget() {
    S.session += 1;
    S.data = null;
    S.busy = false;
    S.open = {};
    S.target = null;
    S.tab = "items";
    S.f.q = S.f.raid = S.f.boss = S.f.slot = S.f.type = "";
    S.f.status = {};
    S.f.mine = false;
    $("q").value = "";
    ["list", "empty", "bosses", "count", "lead", "spoiler-text", "n-vote", "n-seen", "f-raid", "f-boss", "f-slot",
      "f-type", "f-class", "f-spec", "toast"].forEach(function (id) { $(id).textContent = ""; });
    $("toast").hidden = true;
    hideTip();
    if (hover.box) hover.box.textContent = "";
  }

  function signedOut() {
    forget();
    $("main").hidden = true;
    $("tabs").hidden = true;
    $("who").textContent = "";
    if (SIGNIN[turnedAway]) $("signin-text").textContent = SIGNIN[turnedAway];
    turnedAway = null;
    $("signin").hidden = false;
  }

  // Where a link from Discord pointed (#item=...) survives the trip to Discord's sign-in and back.
  function keepPlace() {
    try { if (location.hash) sessionStorage.setItem(KEPT + ".place", location.hash); } catch (e) { /* no matter */ }
  }

  function backToPlace() {
    try {
      var place = sessionStorage.getItem(KEPT + ".place");
      sessionStorage.removeItem(KEPT + ".place");
      if (place && !location.hash) history.replaceState(null, "", location.pathname + place);
    } catch (e) { /* no matter */ }
    if (location.search) history.replaceState(null, "", location.pathname + location.hash);
  }

  function signOut() {
    fetch("/auth/logout", { method: "POST", credentials: "same-origin" }).then(function (r) {
      if (!r.ok) throw new Error("still signed in");
      signedOut();
    }).catch(function () { toast("Couldn't sign you out just now: you're still signed in. Try again.", true); });
  }

  function load(quiet) {
    return api("items").then(function (data) {
      S.data = data;
      if (!data.viewer.officer && S.tab !== "items") S.tab = "items";
      draw();
    }).catch(function (e) {
      if (!quiet && e.message !== "signed out") toast(e.message, true);
    });
  }

  // ---- which rows ---------------------------------------------------------------

  function source() {
    var d = S.data;
    if (S.tab === "seen") return d.seen || [];
    if (S.tab === "vote") return d.items.filter(function (i) { return !i.handling && !i.vote; });
    return d.items;
  }

  function matches(it) {
    var f = S.f;
    if (f.q && it.name.toLowerCase().indexOf(f.q.toLowerCase()) < 0) return false;
    if (f.raid && it.raid !== f.raid) return false;
    if (f.boss && it.boss !== f.boss) return false;
    if (f.slot && it.slot !== f.slot) return false;
    if (f.type && it.type !== f.type) return false;
    var who = f.lighter ? it.classes : it.own;
    if (f.cls && who && who.indexOf(f.cls) < 0) return false;
    if (f.spec && !recommended(it).some(function (e) { return specs()[e[0]].key === f.spec; })) return false;
    if (S.tab === "items") {
      var wanted = Object.keys(f.status);
      if (wanted.length && wanted.indexOf(it.handling || "none") < 0) return false;
      if (f.mine && !it.suggested) return false;
    }
    return true;
  }

  function filtered() {
    var here = S.tab === "items" && (Object.keys(S.f.status).length > 0 || S.f.mine);
    return here || ["q", "raid", "boss", "slot", "type", "cls", "spec"].some(function (k) { return S.f[k]; });
  }

  function hides(it) { return S.tab === "items" && !S.spoilers && !it.dropped && it.id !== S.target; }

  function byName(a, b) { return a.name.localeCompare(b.name); }

  function order(rows) {
    var sort = S.tab === "vote" ? "wanted" : S.f.sort;
    if (sort === "name") return rows.sort(byName);
    if (sort === "wanted") return rows.sort(function (a, b) { return (b.suggestions || 0) - (a.suggestions || 0) || byName(a, b); });
    if (sort === "recent") return rows.sort(function (a, b) { return (b.last_at || 0) - (a.last_at || 0) || byName(a, b); });
    return rows.sort(function (a, b) {
      return place(a.raid, b.raid) || trashLast(a, b) || place(a.boss, b.boss) || slotOf(a) - slotOf(b) || byName(a, b);
    });
  }
  // Within a raid: its bosses, then what its trash drops, then the items nobody has placed.
  function trashLast(a, b) {
    return a.boss && b.boss ? (a.boss === TRASH) - (b.boss === TRASH) : 0;
  }
  function place(a, b) { return a === b ? 0 : a === null ? 1 : b === null ? -1 : a.localeCompare(b); }
  function slotOf(it) { var i = SLOTS.indexOf(it.slot); return i < 0 ? SLOTS.length : i; }

  // ---- recommended items ----------------------------------------------------------

  // An item's entries, from the guides: [the spec's place in the list, how, note if any], with how one of
  // b, s, g (best, in some fights, just below it: all said as recommended, as in the game) or p (before raids).

  function specs() { return S.data.specs || []; }

  // The ones it's recommended for; before raids: those it's only that for.
  function recommended(it, before) { return (it.bis || []).filter(function (e) { return (e[1] === "p") === !!before; }); }

  // "Mage (Fire, Frost), Warlock": a class alone when it's all of its specs. Without their names,
  // just the classes.
  function specNames(entries, classesOnly) {
    var classes = [], by = {};
    entries.forEach(function (e) {
      var spec = specs()[e[0]];
      if (!by[spec.cls]) { by[spec.cls] = []; classes.push(spec.cls); }
      by[spec.cls].push(spec.name + (e[2] ? " " + e[2] : ""));
      by[spec.cls].noted = by[spec.cls].noted || !!e[2];
    });
    return classes.map(function (cls) {
      var all = specs().filter(function (s) { return s.cls === cls; }).length;
      return cls + (classesOnly || (by[cls].length === all && !by[cls].noted) ? "" : " (" + by[cls].join(", ") + ")");
    }).join(", ");
  }

  // Everyone the guides name it for, in an opened row.
  function bisLines(it) {
    var box = el("div", "bis-lines");
    if (!(it.bis || []).length) return box;
    box.appendChild(el("h3", "gap", "Recommended"));
    [false, true].forEach(function (before) {
      var these = recommended(it, before);
      if (!these.length) return;
      var line = el("p", before ? "muted" : "best");
      line.appendChild(el("b", null, before ? "Before raids for " : "For "));
      line.appendChild(document.createTextNode(specNames(these)));
      box.appendChild(line);
    });
    box.appendChild(el("p", "muted sub", "From Wowhead's class guides, as of " + S.data.bis_date + ". A guide, not a ruling."));
    return box;
  }

  // ---- the filters ----------------------------------------------------------------

  function options(select, first, values, chosen) {
    select.textContent = "";
    var none = el("option", null, first);
    none.value = "";
    select.appendChild(none);
    values.forEach(function (v) {
      var o = el("option", null, v);
      o.value = v;
      select.appendChild(o);
    });
    select.value = values.indexOf(chosen) >= 0 ? chosen : "";
    select.classList.toggle("set", select.value !== "");
    return select.value;
  }

  function distinct(rows, key) {
    var seen = {};
    rows.forEach(function (r) { if (r[key]) seen[r[key]] = true; });
    return Object.keys(seen).sort();
  }

  function drawFilters() {
    var rows = source(), f = S.f;
    f.raid = options($("f-raid"), "All raids", distinct(rows, "raid"), f.raid);
    var inRaid = f.raid ? rows.filter(function (r) { return r.raid === f.raid; }) : rows;
    f.boss = options($("f-boss"), "All bosses", distinct(inRaid, "boss"), f.boss);
    var slots = distinct(rows, "slot").sort(function (a, b) { return SLOTS.indexOf(a) - SLOTS.indexOf(b); });
    f.slot = options($("f-slot"), "Any slot", slots, f.slot);
    f.type = options($("f-type"), "Any type", distinct(rows, "type"), f.type);
    var cls = $("f-class");
    options(cls, "Any class", S.data.classes, f.cls);
    Array.prototype.forEach.call(cls.options, function (o) { if (o.value) o.textContent = o.value + " gear"; });
    var spec = $("f-spec"), named = {};
    var keys = specs().filter(function (s) { return !f.cls || s.cls === f.cls; }).map(function (s) {
      named[s.key] = "For " + s.cls + " (" + s.name + ")";
      return s.key;
    });
    f.spec = options(spec, "Recommended for a spec", keys, f.spec);
    Array.prototype.forEach.call(spec.options, function (o) { if (o.value) o.textContent = named[o.value]; });
    $("q").classList.toggle("set", f.q !== "");
    $("sort").value = f.sort;
    $("lighter-label").hidden = !f.cls;
    $("f-lighter").checked = f.lighter;
    $("f-status").hidden = S.tab !== "items";
    $("mine-label").hidden = S.tab !== "items";
    $("sort").hidden = S.tab !== "items";
    Array.prototype.forEach.call($("f-status").children, function (b) {
      b.setAttribute("aria-pressed", f.status[b.dataset.status] ? "true" : "false");
    });
    $("f-mine").checked = f.mine;
    $("clear").hidden = !filtered();
  }

  // ---- one row ----------------------------------------------------------------------

  function icon(it) {
    if (!it.icon) return el("span", "icon tipped");
    var img = el("img", "icon tipped");
    img.src = "icon/" + it.icon + ".jpg";
    img.alt = "";
    img.width = 40; img.height = 40;
    img.loading = "lazy";
    return img;
  }

  function button(text, act, pressed) {
    var b = el("button", "button", text);
    b.type = "button";
    b.dataset.act = act;
    if (pressed !== undefined) b.setAttribute("aria-pressed", pressed ? "true" : "false");
    return b;
  }

  function title(it, extra) {
    var box = el("div", "title");
    var name = el("span", "tipped", it.name);
    box.appendChild(el("div", "name" + (it.quality ? " q" + it.quality : ""))).appendChild(name);
    var sub = [it.kind, extra].filter(Boolean).join(" · ");
    if (sub) box.appendChild(el("div", "sub", sub));
    var classes = specNames(recommended(it), true);
    if (classes) box.appendChild(el("div", "bis", "Recommended for " + classes)).title = "Recommended for " + specNames(recommended(it));
    return box;
  }

  function dropsText(it) {
    if (!it.dropped) return "Not dropped for us yet";
    var times = it.drops <= 1 ? "Dropped once" : "Dropped " + it.drops + " times";
    return it.last ? times + ", last " + it.last : times;
  }

  function suggestButton(it) {
    var b = button(it.suggested ? "Suggested" : "Suggest for council", "suggest", it.suggested);
    if (it.suggestions) b.appendChild(el("span", "n", String(it.suggestions)));
    b.title = it.suggested ? "Take your suggestion back" : "Tell the officers you'd like the council to decide this one";
    return b;
  }

  function voteButtons(it) {
    var seg = el("span", "seg vote");
    [["council", "Council", it.council], ["roll", "Roll", it.roll]].forEach(function (c) {
      var b = el("button", null, c[1]);
      b.type = "button";
      b.dataset.act = "vote";
      b.dataset.choice = c[0];
      b.setAttribute("aria-pressed", it.vote === c[0] ? "true" : "false");
      b.appendChild(el("b", null, String(c[2].length)));
      if (c[2].length) b.title = c[2].join(", ");
      seg.appendChild(b);
    });
    return seg;
  }

  // The item's tooltip, laid out as the game draws it: the name in its quality's colour, then a line
  // each, two-column rows (slot and type, damage and speed) pushed to the edges, effects in green.
  var TIP_COLOURS = { q: 1, q0: 1, q1: 1, q2: 1, q3: 1, q4: 1, q5: 1, q6: 1, q7: 1, q8: 1 };
  var COINS = ["gold", "silver", "copper"];

  function tooltip(it) {
    var box = el("div", "tt");
    it.tip.forEach(function (line, n) {
      var row = el("div", "tt-line" + (n === 0 ? " tt-name" : "") + (TIP_COLOURS[line.c] ? " tt-" + line.c : "") +
        (line.i ? " tt-in" : "") + (line.g ? " tt-gap" : "") + (line.r ? " tt-two" : ""));
      row.appendChild(el("span", null, line.t));
      if (line.r) row.appendChild(el("span", null, line.r));
      if (line.m) {
        line.m.forEach(function (amount, coin) {
          if (!amount && coin < 2) return;
          var money = el("span", "tt-coin tt-" + COINS[coin], String(amount));
          money.setAttribute("aria-label", amount + " " + COINS[coin]);
          row.appendChild(money);
        });
      }
      box.appendChild(row);
    });
    return box;
  }

  var hover = { box: null, id: null };

  function hideTip() {
    if (hover.box) hover.box.hidden = true;
    hover.id = null;
  }

  function placeTip(e) {
    var box = hover.box, gap = 14, w = box.offsetWidth, h = box.offsetHeight;
    var x = e.clientX + gap, y = e.clientY + gap;
    if (x + w > window.innerWidth - 6) x = Math.max(6, e.clientX - gap - w);
    if (y + h > window.innerHeight - 6) y = Math.max(6, window.innerHeight - 6 - h);
    box.style.left = x + "px";
    box.style.top = y + "px";
  }

  // Over an item's picture or name the tooltip follows the mouse, as in game. Not on touch screens,
  // where a tap opens the row and the same tooltip is in it.
  function overItem(e) {
    var on = e.target.closest ? e.target.closest(".tipped") : null;
    if (!on || !window.matchMedia("(hover: hover)").matches) { hideTip(); return; }
    var card = on.closest(".item"), id = card ? Number(card.dataset.id) : 0, it = id ? find(id) : null;
    if (!it) { hideTip(); return; }
    if (!hover.box) {
      hover.box = el("div", "tt-float");
      hover.box.setAttribute("aria-hidden", "true");
      document.body.appendChild(hover.box);
    }
    if (hover.id !== id) {
      hover.box.textContent = "";
      hover.box.appendChild(tooltip(it));
      hover.id = id;
    }
    hover.box.hidden = false;
    placeTip(e);
  }

  function stats(it) {
    var box = el("div");
    box.appendChild(tooltip(it));
    if (it.tip.length < 3) box.appendChild(el("p", "muted gap", "Wowhead doesn't have this item's stats yet."));
    if (it.url) {
      var p = el("p", "gap"), a = el("a", null, "Open on Wowhead");
      a.href = it.url; a.target = "_blank"; a.rel = "noopener noreferrer";
      p.appendChild(a);
      box.appendChild(p);
    }
    box.appendChild(bisLines(it));
    return box;
  }

  function raidMenu(it, current) {
    var pick = el("select", "raid");
    pick.setAttribute("aria-label", "Raid for " + it.name);
    var raids = S.data.raids.slice();
    if (current && raids.indexOf(current) < 0) raids.push(current);
    [["", "Raid not known"]].concat(raids.map(function (r) { return [r, r]; })).forEach(function (r) {
      var o = el("option", null, r[1]);
      o.value = r[0];
      pick.appendChild(o);
    });
    pick.value = current || "";
    return pick;
  }

  function bossBox(it, current) {
    var box = el("input", "boss");
    box.type = "text"; box.maxLength = 80; box.value = current || "";
    box.placeholder = "Boss, or Trash";
    box.setAttribute("list", "bosses");  // the bosses already on the list, so one is spelt one way
    box.setAttribute("aria-label", "Boss that drops " + it.name);
    return box;
  }

  // Officers: where the item drops, when they know better than Wowhead (or Wowhead doesn't say).
  function placeForm(it) {
    var form = el("div", "place");
    var pick = raidMenu(it, it.raid);
    if (it.raid_fixed) {
      pick.disabled = true;
      pick.title = "The game saw it drop there";
    }
    form.appendChild(pick);
    form.appendChild(bossBox(it, it.boss));
    form.appendChild(button("Save", "place"));
    return form;
  }

  function names(list) { return list.length ? list.join(", ") : "nobody yet"; }

  function itemDetail(it, officer) {
    var d = el("div", "detail"), side = el("div");
    d.appendChild(stats(it));
    side.appendChild(el("h3", null, "In our raids"));
    side.appendChild(el("p", null, dropsText(it) + (it.dropped || !it.found ? "." : " (" + it.found + ").")));
    var how = it.handling === "council" ? "Council item: the loot council decides who gets it."
      : it.handling === "roll" ? "Rolled for: main spec before off spec."
      : "Not decided yet: until the officers vote, it's rolled for.";
    side.appendChild(el("p", null, how + (it.in_game ? " (Set in game by the loot master.)" : "")));
    if (it.priority) side.appendChild(el("p", "prio-text", "Priority: " + it.priority));
    if (officer) {
      side.appendChild(el("h3", null, "Officers"));
      var v = el("p", "voters");
      v.appendChild(el("span", "c", "Council: " + names(it.council)));
      v.appendChild(document.createTextNode(" · "));
      v.appendChild(el("span", "r", "Roll: " + names(it.roll)));
      side.appendChild(v);
      side.appendChild(el("p", "muted", plural(S.data.needed, "vote") + " for one side, and more than the other, decide it."));
      if (it.suggestions) {
        var who = it.suggested_by.length ? ": " + it.suggested_by.join(", ") : "";
        side.appendChild(el("p", null, plural(it.suggestions, "raider") + " suggested it for council" + who + "."));
      }
      var form = el("div", "prio"), input = el("input");
      input.type = "text"; input.maxLength = 100; input.value = it.own_priority || "";
      // The game's own note shows until an officer writes one here; it isn't theirs to clear.
      input.placeholder = it.priority && !it.own_priority ? "Set in game. Type to replace it"
        : "Priority, e.g. Warlock priority (empty clears it)";
      input.setAttribute("aria-label", "Priority for " + it.name);
      form.appendChild(input);
      form.appendChild(button("Save", "priority"));
      side.appendChild(form);
      side.appendChild(el("h3", "gap", "Where it drops"));
      side.appendChild(placeForm(it));
      if (it.thread) {
        var talk = el("p", "gap"), link = el("a", null, "Discussion in the officers' channel");
        link.href = it.thread; link.target = "_blank"; link.rel = "noopener noreferrer";
        talk.appendChild(link);
        side.appendChild(talk);
      } else if (S.data.discussion) {
        var open = el("p", "gap"), start = button("Open discussion", "discuss");
        start.title = "Starts a thread about this item in the officers' channel on Discord";
        open.appendChild(start);
        side.appendChild(open);
      }
      if (it.handling !== "council") {
        var own = el("p", "gap");
        own.appendChild(suggestButton(it));
        side.appendChild(own);
      }
    }
    d.appendChild(side);
    return d;
  }

  function moreButton(it, open) {
    var more = el("button", "more", "▾");
    more.type = "button";
    more.dataset.act = "more";
    more.setAttribute("aria-expanded", open ? "true" : "false");
    more.setAttribute("aria-label", "Details of " + it.name);
    return more;
  }

  function itemRow(it) {
    var officer = S.data.viewer.officer, open = !!S.open[it.id];
    var card = el("article", "item" + (open ? " open" : "") + (it.id === S.target ? " target" : ""));
    card.dataset.id = it.id;
    var row = el("div", "row");
    row.appendChild(icon(it));
    row.appendChild(title(it));
    var state = el("div", "state");
    state.appendChild(el("span", "pill" + (it.handling ? " " + it.handling : ""),
      it.handling === "council" ? "Council" : it.handling === "roll" ? "Roll" : "Undecided"));
    if (it.priority) state.appendChild(el("span", "prio-text", it.priority));
    row.appendChild(state);
    row.appendChild(el("div", "drops" + (it.dropped ? " yes" : ""), dropsText(it)));
    var act = el("div", "act");
    if (officer) {
      var notes = [it.thread ? "in discussion" : null, it.suggestions ? it.suggestions + " suggested" : null];
      notes = notes.filter(Boolean).join(" · ");
      if (notes) act.appendChild(el("span", "sub", notes));
      act.appendChild(voteButtons(it));
    } else if (it.handling !== "council") {
      act.appendChild(suggestButton(it));
    }
    row.appendChild(act);
    row.appendChild(moreButton(it, open));
    card.appendChild(row);
    if (open) card.appendChild(itemDetail(it, officer));
    return card;
  }

  function seenRow(it) {
    var open = !!S.open[it.id];
    var card = el("article", "item" + (open ? " open" : ""));
    card.dataset.id = it.id;
    var row = el("div", "row seen");
    row.appendChild(icon(it));
    row.appendChild(title(it, it.level ? "item level " + it.level : null));
    var state = el("div", "state");
    if (!it.boss) state.appendChild(bossBox(it, ""));
    row.appendChild(state);
    var act = el("div", "act answer");
    if (!it.raid) act.appendChild(raidMenu(it, ""));
    act.appendChild(button("Add to the list", "add"));
    act.appendChild(button("Not this one", "skip"));
    row.appendChild(act);
    row.appendChild(moreButton(it, open));
    card.appendChild(row);
    if (open) {
      var d = el("div", "detail");
      d.appendChild(stats(it));
      card.appendChild(d);
    }
    return card;
  }

  // ---- the page ---------------------------------------------------------------------------

  function emptyBox(heading, text, action, label) {
    var box = $("empty");
    box.textContent = "";
    box.appendChild(el("h2", null, heading));
    box.appendChild(el("p", null, text));
    if (action) box.appendChild(button(label, action));
    box.hidden = false;
  }

  function draw() {
    var d = S.data, officer = d.viewer.officer;
    var known = $("bosses");
    known.textContent = "";
    // Trash first: what drops from no boss. Then the bosses already on the page.
    [TRASH].concat(distinct(d.items.concat(d.seen || []), "boss").filter(function (b) { return b !== TRASH; }))
      .forEach(function (boss) { known.appendChild(el("option")).value = boss; });
    $("signin").hidden = true;
    $("main").hidden = false;
    $("preview").hidden = !d.preview;
    Array.prototype.forEach.call($("as").children, function (b) {
      b.setAttribute("aria-pressed", (b.dataset.as === "officer") === officer ? "true" : "false");
    });
    var who = $("who");
    who.textContent = "";
    who.appendChild(el("b", null, d.viewer.name));
    if (officer) who.appendChild(el("span", "badge", "Officer"));
    if (!d.preview) {
      var out = el("button", "link", "Sign out");
      out.type = "button";
      out.addEventListener("click", signOut);
      who.appendChild(out);
    }
    $("tabs").hidden = !officer;
    Array.prototype.forEach.call($("tabs").children, function (b) {
      b.setAttribute("aria-pressed", b.dataset.tab === S.tab ? "true" : "false");
    });
    if (officer) {
      $("n-vote").textContent = String(d.items.filter(function (i) { return !i.handling && !i.vote; }).length);
      $("n-seen").textContent = String((d.seen || []).length);
    }
    $("lead").textContent = LEADS[S.tab];
    drawFilters();
    drawList();
  }

  function drawList() {
    hideTip();
    var all = source(), matching = all.filter(matches);
    var shown = order(matching.filter(function (i) { return !hides(i); }));
    var hidden = matching.length - shown.length;
    var notYet = S.tab === "items" ? all.filter(function (i) { return !i.dropped; }).length : 0;
    $("spoiler").hidden = S.tab !== "items" || notYet === 0;
    $("spoilers").checked = S.spoilers;
    $("spoiler-text").textContent = "Show items that haven't dropped for us yet (" + notYet + ")";
    $("clear").hidden = !filtered();

    var list = $("list"), grouped = S.tab === "seen" || (S.tab === "items" && S.f.sort === "boss"), last = null;
    list.textContent = "";
    shown.forEach(function (it) {
      var key = (it.raid || "") + "|" + (it.boss || "");
      if (grouped && key !== last) {
        last = key;
        var size = shown.filter(function (o) { return (o.raid || "") + "|" + (o.boss || "") === key; }).length;
        var head = el("div", "group");
        head.appendChild(el("h2", null, it.boss || (it.raid ? "Boss not known" : "Not placed yet")));
        if (it.raid) head.appendChild(el("span", "raid", it.raid));
        head.appendChild(el("span", "n", plural(size, "item")));
        list.appendChild(head);
      }
      list.appendChild(S.tab === "seen" ? seenRow(it) : itemRow(it));
    });

    var what = S.tab === "seen" ? "newly seen item" : "item";
    var count = "Showing " + shown.length + " of " + plural(all.length, what);
    if (hidden) count += " · " + hidden + " not dropped yet " + (hidden === 1 ? "is" : "are") + " hidden";
    $("count").textContent = count;

    $("empty").hidden = true;
    if (shown.length) return;
    if (hidden && !filtered()) {
      emptyBox("Nothing has dropped for us yet",
        plural(hidden, "item") + " other players have seen " + (hidden === 1 ? "is" : "are") +
        " on the list, hidden so nobody is spoiled before the raid.", "reveal", "Show them");
    } else if (hidden) {
      emptyBox("Nothing that has dropped for us matches",
        plural(hidden, "match", "matches") + " among the items that haven't dropped yet.", "reveal", "Show them");
    } else if (filtered()) {
      emptyBox("No items match these filters", "Try fewer of them.", "clear", "Clear filters");
    } else if (S.tab === "vote") {
      emptyBox("Nothing needs your vote", "You've voted on every undecided item.");
    } else if (S.tab === "seen") {
      emptyBox("Nothing new", "Every epic other players have seen has been answered.");
    } else {
      emptyBox("The list is empty", "Items appear here once they drop in a raid or an officer adds them.");
    }
  }

  // ---- doing things -----------------------------------------------------------------------

  function find(id) {
    var rows = S.tab === "seen" ? S.data.seen : S.data.items;
    return rows.filter(function (i) { return i.id === id; })[0];
  }

  function replace(item) {
    S.data.items = S.data.items.map(function (i) { return i.id === item.id ? item : i; });
  }

  function send(path, body, done) {
    if (S.busy) return;
    var session = S.session;
    S.busy = true;
    api(path, body).then(done).catch(function (e) {
      if (session !== S.session) return;
      toast(e.message, true);
      return load(true);
    }).then(function () { if (session === S.session) S.busy = false; });
  }

  function act(what, target) {
    if (what === "reveal") { S.spoilers = true; remember(); drawList(); return; }
    if (what === "clear") { clearFilters(); return; }
    var card = target.closest(".item"), id = Number(card.dataset.id), it = find(id);
    if (!it) return;
    if (what === "more") {
      if (S.open[id]) delete S.open[id]; else S.open[id] = true;
      drawList();
    } else if (what === "suggest") {
      send("items/" + id + "/suggest", {}, function (r) {
        replace(r.item);
        toast(r.item.suggested ? "Suggested for council." : "Suggestion taken back.");
        draw();
      });
    } else if (what === "vote") {
      var choice = target.closest("button").dataset.choice;
      send("items/" + id + "/vote", { choice: choice }, function (r) {
        replace(r.item);
        var decided = r.item.handling ? " Decided: " + r.item.handling + "." : "";
        toast("Your vote: " + choice + "." + decided);
        draw();
      });
    } else if (what === "priority") {
      var text = card.querySelector(".prio input").value;
      send("items/" + id + "/priority", { text: text }, function (r) {
        replace(r.item);
        toast(r.item.own_priority ? "Priority set." : "Priority cleared.");
        draw();
      });
    } else if (what === "place") {
      var where = { raid: card.querySelector(".place .raid").value || null, boss: card.querySelector(".place .boss").value };
      send("items/" + id + "/place", where, function (r) {
        replace(r.item);
        toast(r.item.boss === TRASH ? "Drops from trash." : r.item.boss ? "Drops from " + r.item.boss + "." : "Saved.");
        draw();
      });
    } else if (what === "discuss") {
      send("items/" + id + "/discuss", {}, function (r) {
        replace(r.item);
        toast("Thread opened in the officers' channel.");
        draw();
      });
    } else if (what === "add" || what === "skip") {
      var pick = card.querySelector(".answer select"), named = card.querySelector(".state .boss");
      var body = { action: what === "add" ? "import" : "skip", raid: pick && pick.value ? pick.value : null,
                   boss: named ? named.value : "" };
      send("seen/" + id, body, function (r) {
        S.data.seen = S.data.seen.filter(function (i) { return i.id !== id; });
        if (r.item) S.data.items.push(r.item);
        toast(what === "add" ? "Added to the list: " + it.name + "." : "Left off: " + it.name + ".");
        draw();
      });
    }
  }

  function clearFilters() {
    S.f.q = S.f.raid = S.f.boss = S.f.slot = S.f.type = S.f.cls = S.f.spec = "";
    S.f.status = {};
    S.f.mine = false;
    $("q").value = "";
    remember();
    draw();
  }

  function fromHash() {
    var hash = location.hash.replace(/^#/, ""), m = /^item=(\d+)$/.exec(hash);
    if (m) { S.target = Number(m[1]); S.open[S.target] = true; S.tab = "items"; }
    if (hash === "vote" || hash === "seen") S.tab = hash;
  }

  function wire() {
    $("list").addEventListener("click", function (e) {
      var b = e.target.closest("[data-act]");
      if (b) act(b.dataset.act, b);
    });
    $("list").addEventListener("mouseover", overItem);
    $("list").addEventListener("mousemove", function (e) { if (hover.id !== null) placeTip(e); });
    $("list").addEventListener("mouseleave", hideTip);
    window.addEventListener("scroll", hideTip, { passive: true });
    $("list").addEventListener("keydown", function (e) {
      if (e.key === "Enter" && e.target.closest(".prio input")) act("priority", e.target);
      if (e.key === "Enter" && e.target.closest(".place .boss")) act("place", e.target);
    });
    $("empty").addEventListener("click", function (e) {
      var b = e.target.closest("[data-act]");
      if (b) act(b.dataset.act, b);
    });
    $("filters").addEventListener("submit", function (e) { e.preventDefault(); });
    $("q").addEventListener("input", function () {
      S.f.q = this.value.trim();
      this.classList.toggle("set", S.f.q !== "");
      drawList();
    });
    [["f-raid", "raid"], ["f-boss", "boss"], ["f-slot", "slot"], ["f-type", "type"], ["f-class", "cls"],
      ["f-spec", "spec"], ["sort", "sort"]].forEach(function (pair) {
      $(pair[0]).addEventListener("change", function () { S.f[pair[1]] = this.value; remember(); draw(); });
    });
    $("f-status").addEventListener("click", function (e) {
      var b = e.target.closest("[data-status]");
      if (!b) return;
      if (S.f.status[b.dataset.status]) delete S.f.status[b.dataset.status]; else S.f.status[b.dataset.status] = true;
      draw();
    });
    $("f-mine").addEventListener("change", function () { S.f.mine = this.checked; draw(); });
    $("f-lighter").addEventListener("change", function () { S.f.lighter = this.checked; remember(); draw(); });
    $("clear").addEventListener("click", clearFilters);
    $("spoilers").addEventListener("change", function () { S.spoilers = this.checked; remember(); drawList(); });
    $("tabs").addEventListener("click", function (e) {
      var b = e.target.closest("[data-tab]");
      if (!b) return;
      S.tab = b.dataset.tab;
      S.target = null;
      history.replaceState(null, "", S.tab === "items" ? location.pathname : "#" + S.tab);
      draw();
    });
    $("as").addEventListener("click", function (e) {
      var b = e.target.closest("[data-as]");
      if (!b) return;
      document.cookie = "preview_as=" + b.dataset.as + "; path=/; SameSite=Lax";
      load();
    });
    window.addEventListener("hashchange", function () { fromHash(); if (S.data) draw(); });
    // Other people vote too: look again every minute while the page is in view and nothing is being typed.
    setInterval(function () {
      var typing = document.activeElement && /^(INPUT|SELECT)$/.test(document.activeElement.tagName);
      if (S.data && !document.hidden && !S.busy && !typing) load(true);
    }, 60000);
  }

  recall();
  backToPlace();
  fromHash();
  wire();
  $("signin-link").addEventListener("click", keepPlace);
  load().then(function () {
    if (S.target === null) return;
    var card = document.querySelector('.item[data-id="' + S.target + '"]');
    if (card) card.scrollIntoView({ block: "center" });
  });
})();
