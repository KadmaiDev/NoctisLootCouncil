// Runs the loot page's script (bot/static/loot.js) in Node on a DOM just big enough for it, and
// checks what stays in the page once someone is signed out. test_page_script.py runs this.
"use strict";
const assert = require("assert"), fs = require("fs"), path = require("path"), vm = require("vm");
const STATIC = path.join(__dirname, "..", "..", "bot", "static");

class Node {
  constructor(tag) {
    Object.assign(this, { tag, children: [], dataset: {}, style: {}, attributes: {}, on: {}, hidden: false, own: "", value: "", className: "" });
    this.classList = { toggle() {}, add() {}, remove() {} };
  }
  get options() { return this.children; }
  get textContent() { return this.own + this.children.map((c) => c.textContent).join(" "); }
  set textContent(t) { this.own = String(t); this.children = []; }
  appendChild(c) { this.children.push(c); c.parent = this; return c; }
  setAttribute(k, v) { this.attributes[k] = v; }
  addEventListener(k, fn) { (this.on[k] = this.on[k] || []).push(fn); }
  fire(k, e) { (this.on[k] || []).forEach((fn) => fn.call(this, Object.assign({ target: this, preventDefault() {} }, e))); }
  all() { return [this].concat(...this.children.map((c) => c.all())); }
}

function open(answers) {
  const byId = {}, body = new Node("body"), wins = new Node("window");
  for (const m of fs.readFileSync(path.join(STATIC, "loot.html"), "utf8").matchAll(/<(\w+)[^>]*\bid="([^"]+)"/g)) {
    byId[m[2]] = body.appendChild(new Node(m[1]));
  }
  const page = { byId, body, asked: [], timers: [] };
  const location = { hash: "", search: "", pathname: "/loot/" };
  const store = { getItem: () => null, setItem() {}, removeItem() {} };
  const document = { getElementById: (id) => byId[id], createElement: (t) => new Node(t), querySelector: () => null,
    createTextNode: (t) => { const n = new Node("#text"); n.own = t; return n; }, body, hidden: false, activeElement: null };
  const window = { addEventListener: (k, fn) => wins.addEventListener(k, fn), matchMedia: () => ({ matches: true }), innerWidth: 1000, innerHeight: 800 };
  const fetch = (url, options) => {
    page.asked.push(url);
    return Promise.resolve(answers(url, options)).then(([status, json]) => ({ status, ok: status < 400, json: () => Promise.resolve(json) }));
  };
  vm.runInNewContext(fs.readFileSync(path.join(STATIC, "loot.js"), "utf8"), { document, window, location, fetch,
    history: { replaceState() {} }, localStorage: store, sessionStorage: store, setInterval: (fn) => page.timers.push(fn), setTimeout: () => 0, clearTimeout() {} });
  page.go = (hash) => { location.hash = hash; wins.fire("hashchange"); };
  page.button = (text) => body.all().find((n) => n.tag === "button" && n.textContent === text);
  return page;
}

const item = { id: 1, name: "Sash of the Unseen", quality: 4, kind: "Waist", slot: "Waist", type: "Cloth", classes: null, own: null, raid: "Hyjal Summit",
  boss: "Kathris", tip: [{ t: "Sash of the Unseen" }], url: null, icon: null, handling: null, in_game: false, priority: "Warlock priority",
  own_priority: null, suggestions: 1, suggested: false, dropped: true, drops: 1, last: null, last_at: 1, found: null, bis: [[0, "b"], [1, "g"], [2, "s", "against Undead"]],
  council: ["Seren"], roll: [], vote: null, suggested_by: ["Bibble"], priority_by: null, thread: null, raid_fixed: false };
const list = { viewer: { name: "Seren", officer: true }, preview: false, needed: 3, classes: ["Warlock"], items: [item], discussion: true,
  seen: [{ ...item, id: 2, name: "Soulrip Staff" }], raids: ["Hyjal Summit"], bis_date: "29 December 2026",
  specs: [["Druid", "Balance"], ["Mage", "Fire"], ["Mage", "Frost"]].map(([cls, name]) => ({ key: (cls + "-" + name).toLowerCase(), cls, name })) };
const settle = async () => { for (let i = 0; i < 20; i++) await null; };
const SECRETS = /Sash|Soulrip|Seren|Bibble|Kathris|Hyjal|Warlock/;

function nothingLeft(page) {
  assert(!SECRETS.test(page.body.textContent), "still in the page: " + page.body.textContent);
  assert(!page.body.all().some((n) => SECRETS.test(n.value) || SECRETS.test(JSON.stringify(n.attributes))), "still in the page's boxes");
  assert(page.byId.main.hidden && page.byId.tabs.hidden && !page.byId.signin.hidden, "the sign-in is showing");
}

const tests = {
  async "a session that ran out leaves nothing, whatever is pressed next"() {
    let signedIn = true;
    const page = open(() => signedIn ? [200, list] : [401, {}]);
    await settle();
    page.go("#item=1");
    assert(/Sash of the Unseen/.test(page.byId.list.textContent) && /Bibble/.test(page.byId.list.textContent));
    const row = page.byId.list.all().find((n) => n.className.includes("tipped"));
    row.closest = (what) => what === ".tipped" ? row : { dataset: { id: "1" } };
    page.byId.list.fire("mouseover", { target: row, clientX: 1, clientY: 1 }); // its tooltip floats
    signedIn = false;
    page.timers[0]();
    await settle();
    nothingLeft(page);
    for (const hash of ["#vote", "#seen", "#item=1", ""]) { page.go(hash); nothingLeft(page); }
    const asked = page.asked.length;
    page.timers[0]();
    assert.strictEqual(page.asked.length, asked);
  },
  async "an answer that arrives after signing out isn't drawn"() {
    let late, lists = 0;
    const page = open((url) => url === "/auth/logout" ? [200, { ok: true }] : lists++ ? new Promise((r) => { late = r; }) : [200, list]);
    await settle();
    page.timers[0]();
    page.button("Sign out").fire("click");
    await settle();
    nothingLeft(page);
    late([200, list]);
    await settle();
    nothingLeft(page);
  },
  async "a sign-out that failed says so and stays signed in"() {
    const page = open((url) => url === "/auth/logout" ? [502, {}] : [200, list]);
    await settle();
    page.button("Sign out").fire("click");
    await settle();
    assert(page.byId.signin.hidden && !page.byId.main.hidden && /Sash/.test(page.byId.list.textContent));
    assert(/still signed in/.test(page.byId.toast.textContent) && !page.byId.toast.hidden);
  },
  async "who an item is best for: on its row, by spec when it's opened, and as a filter"() {
    const other = { ...item, id: 3, name: "Belt of Nobody", bis: [] };
    const older = { ...item, id: 4, name: "Cord of Before" };
    delete older.bis;
    const page = open(() => [200, { ...list, items: [item, other, older] }]);
    await settle();
    const text = () => page.byId.list.textContent;
    assert(/BiS: Druid, Mage/.test(text()) && /Belt of Nobody/.test(text()) && /Cord of Before/.test(text()));
    page.go("#item=1");
    assert(/Best in slot: +Druid +Best in some fights: +Mage \(Frost against Undead\) +Just below the best: +Mage \(Fire\)/.test(text()), text());
    assert(/as of 29 December 2026/.test(text()));
    page.go("");
    const pick = page.byId["f-spec"];
    assert.deepStrictEqual(pick.options.map((o) => o.textContent), ["BiS for a spec", "BiS: Druid (Balance)", "BiS: Mage (Fire)", "BiS: Mage (Frost)"]);
    pick.value = "mage-frost";
    pick.fire("change");
    assert(/Sash/.test(text()) && !/Belt|Cord/.test(text()));
    pick.value = "mage-fire"; // only just below the best
    pick.fire("change");
    assert(!/Sash|Belt|Cord/.test(text()));
    assert(!page.byId.clear.hidden);
    page.byId.clear.fire("click");
    assert(/Sash/.test(text()) && /Belt/.test(text()) && page.byId["f-spec"].value === "");
  },
  async "the game's own priority is shown, but isn't in the officer's box"() {
    const page = open(() => [200, list]);
    await settle();
    page.go("#item=1");
    assert(/Priority: Warlock priority/.test(page.byId.list.textContent));
    const box = page.byId.list.all().find((n) => n.tag === "input" && n.maxLength === 100);
    assert.strictEqual(box.value, "");
    assert(/Set in game/.test(box.placeholder));
  },
};

(async () => {
  let failed = 0;
  for (const [name, test] of Object.entries(tests)) {
    try { await test(); console.log("ok   " + name); } catch (e) { failed++; console.log("FAIL " + name + "\n" + e.stack); }
  }
  process.exit(failed ? 1 : 0);
})();
