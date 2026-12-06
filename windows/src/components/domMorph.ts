/**
 * Lightweight, zero-dependency in-place DOM Morpher for WebView2.
 *
 * Guarantees:
 * - Reuses existing DOM nodes via `data-key` / `id` (never destroys `<input>`, `<textarea>`,
 *   or spinning `<svg class="refresh-svg">` across telemetry polls or keystrokes).
 * - Preserves browser Undo/Redo history, `<textarea>.scrollTop`, IME composition,
 *   hover/active states, text selection, and CSS transitions (`.progress-fill`, `.toggle-switch`).
 * - Respects `data-morph-skip="true"` (owned by `scrollbar.ts`),
 *   `data-morph-preserve-style="true"` (`.magpie-scroll` dynamic `overflowY`),
 *   and `data-no-attr-value="true"` (password input never written to HTML `value` attr).
 */

export interface MorphOptions {
  activeElement?: unknown;
}

interface MorphAttrLike {
  name: string;
  value: string;
}

interface MorphNodeLike {
  readonly nodeType: number;
  nodeValue: string | null;
  readonly firstChild: MorphNodeLike | null;
  readonly nextSibling: MorphNodeLike | null;
  readonly childNodes: ArrayLike<MorphNodeLike>;
  remove(): void;
  insertBefore(node: MorphNodeLike, ref: MorphNodeLike | null): MorphNodeLike;
}

interface MorphElementLike extends MorphNodeLike {
  readonly tagName: string;
  readonly namespaceURI: string | null;
  readonly id: string;
  readonly attributes: ArrayLike<MorphAttrLike>;
  value?: string;
  getAttribute(name: string): string | null;
  setAttribute(name: string, value: string): void;
  removeAttribute(name: string): void;
}

const ELEMENT_NODE = 1;
const TEXT_NODE = 3;

function isElementNode(node: MorphNodeLike | null | undefined): node is MorphElementLike {
  return Boolean(node && node.nodeType === ELEMENT_NODE);
}

function getNodeKey(node: MorphNodeLike | null | undefined): string | null {
  if (!isElementNode(node)) return null;
  const dataKey = node.getAttribute("data-key");
  if (dataKey) return `k:${dataKey}`;
  if (node.id) return `i:${node.id}`;
  return null;
}

function isSameElementKind(a: MorphElementLike, b: MorphElementLike): boolean {
  return a.tagName === b.tagName && a.namespaceURI === b.namespaceURI;
}

function syncAttributes(liveEl: MorphElementLike, nextEl: MorphElementLike): void {
  const preserveStyle = liveEl.getAttribute("data-morph-preserve-style") === "true";
  const isInput = liveEl.tagName === "INPUT";

  const nextAttrs = nextEl.attributes;
  for (let i = 0; i < nextAttrs.length; i++) {
    const attr = nextAttrs[i];
    const name = attr.name;
    if (name === "value" && isInput) continue;
    if (name === "style" && preserveStyle) continue;
    if (liveEl.getAttribute(name) !== attr.value) {
      liveEl.setAttribute(name, attr.value);
    }
  }

  // Snapshot attribute names before removing so index iteration stays stable.
  const liveAttrs = liveEl.attributes;
  const toRemove: string[] = [];
  for (let i = 0; i < liveAttrs.length; i++) {
    const name = liveAttrs[i].name;
    if (name === "value" && isInput) continue;
    if (name === "style" && preserveStyle) continue;
    if (nextEl.getAttribute(name) === null) {
      toRemove.push(name);
    }
  }
  for (let i = 0; i < toRemove.length; i++) {
    liveEl.removeAttribute(toRemove[i]);
  }
}

function resolveActiveElement(opts?: MorphOptions): unknown {
  if (opts && "activeElement" in opts) {
    return opts.activeElement;
  }
  return typeof document !== "undefined" ? document.activeElement : null;
}

export function morphElement(
  liveEl: unknown,
  nextEl: unknown,
  opts?: MorphOptions,
): void {
  const live = liveEl as MorphElementLike;
  const next = nextEl as MorphElementLike;
  if (live.getAttribute("data-morph-skip") === "true") {
    return;
  }

  syncAttributes(live, next);

  const activeEl = resolveActiveElement(opts);
  const tag = live.tagName;

  if (tag === "INPUT") {
    if (
      live.getAttribute("data-no-attr-value") !== "true" &&
      live !== activeEl
    ) {
      const nextVal = next.getAttribute("value") ?? "";
      if (live.value !== nextVal) {
        live.value = nextVal;
      }
    }
    return;
  }

  if (tag === "TEXTAREA") {
    // Never morph `<textarea>` child text nodes; sync `.value` only when unfocused.
    if (live !== activeEl) {
      const nextVal = next.value ?? "";
      if (live.value !== nextVal) {
        live.value = nextVal;
      }
    }
    return;
  }

  morphChildren(live, next, opts);
}

export function morphChildren(
  liveParent: unknown,
  nextParent: unknown,
  opts?: MorphOptions,
): void {
  const liveP = liveParent as MorphNodeLike;
  const nextP = nextParent as MorphNodeLike;

  const nextChildren: MorphNodeLike[] = [];
  for (let i = 0; i < nextP.childNodes.length; i++) {
    nextChildren.push(nextP.childNodes[i]);
  }

  const keyedLive = new Map<string, MorphElementLike>();
  for (let cur = liveP.firstChild; cur; cur = cur.nextSibling) {
    const k = getNodeKey(cur);
    if (k && isElementNode(cur)) {
      keyedLive.set(k, cur);
    }
  }

  const upcomingKeys = new Set<string>();
  for (let i = 0; i < nextChildren.length; i++) {
    const k = getNodeKey(nextChildren[i]);
    if (k) upcomingKeys.add(k);
  }

  let liveCursor: MorphNodeLike | null = liveP.firstChild;

  for (let i = 0; i < nextChildren.length; i++) {
    const nextNode = nextChildren[i];
    const nextKey = getNodeKey(nextNode);

    if (nextKey !== null) {
      upcomingKeys.delete(nextKey);
      const matched = keyedLive.get(nextKey);
      if (
        matched &&
        isElementNode(nextNode) &&
        isSameElementKind(matched, nextNode)
      ) {
        keyedLive.delete(nextKey);
        // Remove obsolete nodes sitting before `matched` so `matched` stays stationary in the DOM
        // (prevents Chromium from resetting `.magpie-scroll` `scrollTop` when removing a preceding banner/panel).
        while (liveCursor && liveCursor !== matched) {
          const curKey = getNodeKey(liveCursor);
          if (curKey !== null && upcomingKeys.has(curKey)) {
            break;
          }
          const obsolete = liveCursor;
          liveCursor = liveCursor.nextSibling;
          if (curKey !== null) keyedLive.delete(curKey);
          obsolete.remove();
        }
        if (matched === liveCursor) {
          liveCursor = matched.nextSibling;
        } else {
          liveP.insertBefore(matched, liveCursor);
        }
        morphElement(matched, nextNode, opts);
      } else {
        liveP.insertBefore(nextNode, liveCursor);
      }
      continue;
    }

    // Clear obsolete keyed nodes sitting at `liveCursor` so unkeyed siblings align in place.
    while (liveCursor) {
      const curKey = getNodeKey(liveCursor);
      if (curKey === null || upcomingKeys.has(curKey)) {
        break;
      }
      const obsolete = liveCursor;
      liveCursor = liveCursor.nextSibling;
      keyedLive.delete(curKey);
      obsolete.remove();
    }

    if (liveCursor && getNodeKey(liveCursor) === null) {
      if (
        liveCursor.nodeType === TEXT_NODE &&
        nextNode.nodeType === TEXT_NODE
      ) {
        if (liveCursor.nodeValue !== nextNode.nodeValue) {
          liveCursor.nodeValue = nextNode.nodeValue;
        }
        liveCursor = liveCursor.nextSibling;
        continue;
      }

      if (
        isElementNode(liveCursor) &&
        isElementNode(nextNode) &&
        isSameElementKind(liveCursor, nextNode)
      ) {
        const target = liveCursor;
        liveCursor = liveCursor.nextSibling;
        morphElement(target, nextNode, opts);
        continue;
      }

      // Incompatible unkeyed node type/tag: insert replacement before removing old node.
      const obsolete = liveCursor;
      liveCursor = liveCursor.nextSibling;
      liveP.insertBefore(nextNode, obsolete);
      obsolete.remove();
      continue;
    }

    // `liveCursor` is null or holds a keyed node needed later: insert `nextNode` before it.
    liveP.insertBefore(nextNode, liveCursor);
  }

  // Remove any trailing live nodes no longer present in `nextParent`.
  while (liveCursor) {
    const trailing = liveCursor;
    liveCursor = liveCursor.nextSibling;
    trailing.remove();
  }
}
