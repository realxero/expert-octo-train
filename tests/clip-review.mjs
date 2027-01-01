// Smoke-test our own generated HTML, with the complete tracks, without a browser.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";

const html = readFileSync(process.argv[2], "utf8");
const payload = html.match(/<script id="data" type="application\/json">([^<]+)<\/script>/)[1];
const source = html.match(/<script>\s*([\s\S]+?)<\/script>/)[1];
const data = JSON.parse(payload);
const elements = new Map();
for (const [, id] of html.matchAll(/\bid="([^"]+)"/g)) {
    elements.set(id, {
        value: "1", children: [],
        add(item) { this.children.push(item); },
        appendChild(item) { this.children.push(item); },
        replaceChildren() { this.children = []; },
    });
}
const get = id => elements.get(id);
get("data").textContent = payload;
get("props").checked = get("trails").checked = true;
let strokes = 0, tick = 50;
function point(x, y) {
    assert(Number.isFinite(x) && Number.isFinite(y), "non-finite projected vertex");
}
const ctx = {
    setTransform() {}, createLinearGradient() { return { addColorStop() {} }; },
    fillText() {}, fillRect() {}, moveTo: point, lineTo: point, beginPath() {},
    stroke() { assert(Number.isFinite(this.lineWidth)); strokes++; }
};
const stage = get("stage"), select = get("scene"), position = get("position");
Object.assign(stage, {clientWidth: 460, clientHeight: 320, getContext: () => ctx, setPointerCapture() {}});
const events = {};
runInNewContext(source, {
    document: { getElementById: get, createElement: () => ({}) },
    window: { devicePixelRatio: 2, addEventListener(name, handler) { events[name] = handler; } },
    performance: { now: () => tick },
    Option: class { constructor(label, value) { this.label = label; this.value = value; } },
    requestAnimationFrame(handler) { events.frame = handler; }
}, {timeout: 5000});
assert.equal(select.children.length, 8);
assert.equal(stage.width, 920);
let frames = 0;
for (const [index, s] of data.scenes.entries()) {
    select.selectedIndex = index;
    select.onchange();
    assert.equal(position.max, data.tracks[s.me].length - 1);
    assert.equal(get("marks").children.length, s.samples.length);
    assert.equal(get("partner").hidden, !s.other);
    for (const id of ["top", "front", "side", "reset"]) get(id).onclick();
    stage.onpointerdown({pointerId: 2, clientX: 5, clientY: 15});
    stage.onpointermove({clientX: 210, clientY: 30});
    stage.onlostpointercapture();
    for (let i = 0; i <= position.max; i++) {
        strokes = 0;
        position.value = i;
        position.oninput();
        assert(strokes >= (s.other ? 120 : 90), s.id + " frame " + i);
        frames++;
    }
    const focus=get("focus");
    for(const mode of ["left","right","other-left","other-right"]){
        const unavailable=!s.other||s.id==="frisk";
        if(mode.startsWith("other")){
            assert.equal(get(mode).disabled,unavailable);
            if(unavailable)continue;
        }
        strokes=0;
        focus.value=mode;focus.oninput();
        assert(strokes>=30, "missing finger joints in "+s.id+" "+mode);
    }
    focus.value="all";focus.oninput();
    get("play").onclick();
    events.frame(tick - 30);
    assert.equal(position.value, 0);
    events.frame(tick += 100);
    assert.equal(position.value, 3);
    get("back").onclick();
    assert.equal(position.value, 2);
    events.keydown({key: "ArrowRight", target: {matches: css => css === "button"}, preventDefault() {}});
    assert.equal(position.value, 3);
    get("marks").children[0].onclick();
    assert.equal(position.value, Math.round(s.samples[0] * 30));
}
console.log("LFR viewer checked playback and projections across", frames, "simulated scene frames");
