import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");

test("SVG icon click delegation resolves enclosing [data-action] button (Element vs HTMLElement)", () => {
  // Simulate WebView2/DOM inheritance hierarchy:
  // EventTarget -> Node -> Element -> { HTMLElement, SVGElement }
  class MockElement {
    constructor(tag, attrs = {}, parent = null) {
      this.tag = tag;
      this.attrs = attrs;
      this.parent = parent;
    }
    closest(selector) {
      if (selector === "[data-action]") {
        let cur = this;
        while (cur) {
          if (cur.attrs["data-action"]) return cur;
          cur = cur.parent;
        }
      }
      return null;
    }
  }
  class MockHTMLElement extends MockElement {}
  class MockSVGElement extends MockElement {}

  const gearButton = new MockHTMLElement("button", {
    "data-action": "open-settings",
  });
  const gearSvg = new MockSVGElement("svg", {}, gearButton);
  const gearPath = new MockSVGElement("path", {}, gearSvg);

  // Unfixed predicate (`instanceof HTMLElement`) drops clicks on `<svg>` / `<path>`!
  const unfixedResolve = (evTarget) =>
    evTarget instanceof MockHTMLElement
      ? evTarget.closest("[data-action]")
      : null;
  assert.equal(unfixedResolve(gearPath), null);

  // Fixed predicate (`instanceof Element`) resolves `<button data-action="open-settings">` on 1st click!
  const fixedResolve = (evTarget) =>
    evTarget instanceof MockElement ? evTarget.closest("[data-action]") : null;
  assert.equal(fixedResolve(gearPath), gearButton);

  // Verify production source files (or isolated red-green test fixtures via env override)
  // never guard `.closest(...)` with `instanceof HTMLElement` (which rejects `SVGElement`),
  // and enforce `button[data-action] * { pointer-events: none; }` + pointerdown deferral guard.
  const mainTsPath =
    process.env.MIFIBAR_TEST_MAIN_TS ?? path.join(rootDir, "src/main.ts");
  const inputsTsPath =
    process.env.MIFIBAR_TEST_INPUTS_TS ??
    path.join(rootDir, "src/components/inputs.ts");
  const themeCssPath =
    process.env.MIFIBAR_TEST_THEME_CSS ??
    path.join(rootDir, "src/styles/theme.css");

  const mainTs = fs.readFileSync(mainTsPath, "utf8");
  const inputsTs = fs.readFileSync(inputsTsPath, "utf8");
  const themeCss = fs.readFileSync(themeCssPath, "utf8");

  const brokenClosestGuard =
    /instanceof\s+HTMLElement\s*\?\s*[^:;]+\.closest(?:<[^>]+>)?\(/;
  // Paired positive check proving `brokenClosestGuard` catches the exact unfixed TS pattern:
  assert.match(
    'const target =\n  ev.target instanceof HTMLElement\n    ? ev.target.closest<HTMLElement>("[data-action]")\n    : null;',
    brokenClosestGuard,
  );

  assert.doesNotMatch(mainTs, brokenClosestGuard);
  assert.doesNotMatch(inputsTs, brokenClosestGuard);
  assert.match(
    mainTs,
    /ev\.target\s+instanceof\s+Element\s*\?\s*ev\.target\.closest/,
  );
  assert.match(mainTs, /isPointerDownOnAction/);
  assert.match(
    themeCss,
    /button\[data-action\]\s*\*\s*\{\s*pointer-events:\s*none;\s*\}/,
  );
});

test("Zero-gutter overlay scrollbar, flush SMS pre-wrap body, and Mac SMS action parity", () => {
  const themeCss = fs.readFileSync(
    path.join(rootDir, "src/styles/theme.css"),
    "utf8",
  );
  const smsTs = fs.readFileSync(
    path.join(rootDir, "src/views/SmsView.ts"),
    "utf8",
  );
  const mainTs = fs.readFileSync(path.join(rootDir, "src/main.ts"), "utf8");
  const scrollbarTs = fs.readFileSync(
    path.join(rootDir, "src/components/scrollbar.ts"),
    "utf8",
  );

  // 1. `.magpie-scroll` must hide native layout-reserving scrollbars (`scrollbar-width: none`)
  //    and render `.magpie-scrollbar-rail` overlay so left/right 16px margins stay strictly symmetric.
  assert.match(themeCss, /\.magpie-scroll\s*\{[^}]*scrollbar-width:\s*none;/);
  assert.doesNotMatch(themeCss, /overflow-y:\s*overlay/);
  assert.match(scrollbarTs, /magpie-scrollbar-rail/);

  // 2. `.mono` must include Microsoft YaHei UI fallback before sans-serif (never bare `monospace` -> SimSun).
  assert.match(themeCss, /\.mono\s*\{[^}]*Microsoft YaHei UI/);
  assert.doesNotMatch(themeCss, /\.mono\s*\{[^}]*ui-monospace,\s*monospace/);

  // 3. `.sms-body-text` (`white-space: pre-wrap`) must never wrap `${escapeHtml(...)}` with template newlines/spaces.
  const indentedPreWrap = /class="sms-body-text">\s+\$\{/;
  assert.match(
    '<div class="sms-body-text">\n        ${escapeHtml(cleanBody)}\n      </div>',
    indentedPreWrap,
  );
  assert.doesNotMatch(smsTs, indentedPreWrap);
  assert.match(
    smsTs,
    /<div class="sms-body-text">\$\{escapeHtml\(cleanBody\)\}<\/div>/,
  );

  // 4. Extra `"复制"` (`copy-sms-body`) button must remain absent (matching macOS `SmsTabView.swift`).
  assert.doesNotMatch(smsTs, /copy-sms-body/);
  assert.doesNotMatch(mainTs, /copy-sms-body/);

  // 5. Persistent `.magpie-scroll` spine patcher + wheel-settle guard + 1.1.1 version parity.
  assert.match(mainTs, /patchAppDomPreservingScroll/);
  assert.match(mainTs, /isWheelScrolling\(\)/);
  assert.doesNotMatch(
    themeCss,
    /\.magpie-scrollbar-rail\s*\{[^}]*transition:\s*opacity/,
  );
  const pkgJson = JSON.parse(
    fs.readFileSync(path.join(rootDir, "package.json"), "utf8"),
  );
  const tauriConf = JSON.parse(
    fs.readFileSync(path.join(rootDir, "src-tauri/tauri.conf.json"), "utf8"),
  );
  assert.equal(pkgJson.version, "1.1.1");
  assert.equal(tauriConf.version, "1.1.1");
  // 6. `scrollbar.ts` must never attach `{ passive: false }` wheel listeners or synthetic JS overscroll timers.
  const nonPassiveWheel = /passive:\s*false/;
  assert.match("{ passive: false }", nonPassiveWheel);
  assert.doesNotMatch(scrollbarTs, nonPassiveWheel);
  assert.doesNotMatch(scrollbarTs, /applyElasticOverscroll/);
  assert.match(scrollbarTs, /passive:\s*true/);
});
