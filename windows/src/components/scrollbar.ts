/**
 * Zero-layout-shift thin overlay scrollbar matching `MagpieScrollView.swift`
 * (`380 -> 348 px` symmetric `16 px` margins).
 *
 * - Native WebView2 scrollbars are hidden (`scrollbar-width: none`), reserving 0 px layout width.
 * - Uses `{ passive: true }` on all wheel/scroll listeners so Chromium's GPU compositor scrolls
 *   at full native frame rate with zero main-thread blocking and zero boundary hang.
 * - Caches rail/thumb refs & last applied geometry in a `WeakMap`, batches scroll updates via
 *   `requestAnimationFrame`, avoids Read-Write-Read layout thrashing during thumb drags, and
 *   only re-attaches `ResizeObserver` when mounted scroll/content elements actually change.
 */

export function renderMagpieScroll(
  scrollKey: string,
  innerHtml: string,
): string {
  return `<div class="magpie-scroll-wrap" data-key="scroll:${scrollKey}"><div class="magpie-scroll" data-scroll-key="${scrollKey}" data-morph-preserve-style="true">${innerHtml}</div><div class="magpie-scrollbar-rail" data-morph-skip="true" aria-hidden="true"><div class="magpie-scrollbar-thumb"></div></div></div>`;
}

const TOP_INSET = 2;
const BOTTOM_INSET = 4;
const MIN_THUMB_HEIGHT = 28;
const WHEEL_SETTLE_MS = 240;
const GEOMETRY_EPSILON = 0.1;

interface ActiveDragState {
  scroller: HTMLElement;
  rail: HTMLElement;
  pointerId: number;
  grabOffsetInThumb: number;
}

interface ScrollbarCache {
  rail: HTMLElement;
  thumb: HTMLElement;
  visible: boolean;
  overflowY: string;
  lastHeight: number;
  lastTop: number;
  scrollRafId: number | null;
}

let activeDrag: ActiveDragState | null = null;
let resizeObserver: ResizeObserver | null = null;
let observedTargets = new Set<Element>();
let wheelActiveUntil = 0;
let wheelSettleTimer: number | null = null;
const scrollbarCaches = new WeakMap<HTMLElement, ScrollbarCache>();

function getScrollbarCache(scroller: HTMLElement): ScrollbarCache | null {
  const cached = scrollbarCaches.get(scroller);
  if (cached && cached.rail.isConnected && cached.thumb.isConnected) {
    return cached;
  }
  const wrap = scroller.parentElement;
  if (!wrap) return null;
  const rail = wrap.querySelector<HTMLElement>(":scope > .magpie-scrollbar-rail");
  const thumb = rail?.querySelector<HTMLElement>(":scope > .magpie-scrollbar-thumb");
  if (!rail || !thumb) return null;

  const entry: ScrollbarCache = {
    rail,
    thumb,
    visible: rail.classList.contains("visible"),
    overflowY: scroller.style.overflowY,
    lastHeight: -1,
    lastTop: -1,
    scrollRafId: null,
  };
  scrollbarCaches.set(scroller, entry);
  return entry;
}

function getDocumentLayoutHeight(scroller: HTMLElement): number {
  const content = scroller.firstElementChild;
  if (content instanceof HTMLElement) {
    return content.offsetHeight;
  }
  return scroller.scrollHeight;
}

function computeThumbMetrics(
  scroller: HTMLElement,
  railHeight: number,
): { thumbTop: number; thumbHeight: number; travel: number; maxScroll: number } | null {
  const viewportH = scroller.clientHeight;
  const docH = getDocumentLayoutHeight(scroller);
  if (viewportH <= 16 || docH <= viewportH + 1) {
    return null;
  }
  const trackH = Math.max(0, railHeight - TOP_INSET - BOTTOM_INSET);
  if (trackH <= 12) {
    return null;
  }
  const maxScroll = Math.max(1, docH - viewportH);
  const thumbHeight = Math.max(
    MIN_THUMB_HEIGHT,
    Math.min(trackH, trackH * (viewportH / docH)),
  );
  const travel = Math.max(0, trackH - thumbHeight);
  const fraction = Math.min(1, Math.max(0, scroller.scrollTop / maxScroll));
  const thumbTop = TOP_INSET + travel * fraction;
  return { thumbTop, thumbHeight, travel, maxScroll };
}

function applyThumbVisuals(
  scroller: HTMLElement,
  cache: ScrollbarCache,
  thumbHeight: number,
  thumbTop: number,
): void {
  if (cache.overflowY !== "auto") {
    scroller.style.overflowY = "auto";
    cache.overflowY = "auto";
  }
  if (!cache.visible) {
    cache.rail.classList.add("visible");
    cache.visible = true;
  }
  if (Math.abs(thumbHeight - cache.lastHeight) >= GEOMETRY_EPSILON) {
    cache.thumb.style.height = `${thumbHeight.toFixed(1)}px`;
    cache.lastHeight = thumbHeight;
  }
  if (Math.abs(thumbTop - cache.lastTop) >= GEOMETRY_EPSILON) {
    cache.thumb.style.transform = `translateY(${thumbTop.toFixed(1)}px)`;
    cache.lastTop = thumbTop;
  }
}

export function updateSingleScrollbar(scroller: HTMLElement): void {
  const cache = getScrollbarCache(scroller);
  if (!cache) return;

  const railH = cache.rail.clientHeight || scroller.clientHeight;
  const geo = computeThumbMetrics(scroller, railH);
  if (!geo) {
    if (cache.visible) {
      cache.rail.classList.remove("visible");
      cache.visible = false;
    }
    if (cache.overflowY !== "hidden") {
      scroller.style.overflowY = "hidden";
      cache.overflowY = "hidden";
    }
    if (scroller.scrollTop !== 0) {
      scroller.scrollTop = 0;
    }
    cache.lastHeight = -1;
    cache.lastTop = -1;
    return;
  }

  applyThumbVisuals(scroller, cache, geo.thumbHeight, geo.thumbTop);
}

export function syncOverlayScrollbars(root: HTMLElement): void {
  const scrollers = root.querySelectorAll<HTMLElement>(".magpie-scroll");
  const nextTargets = new Set<Element>();

  scrollers.forEach((scroller) => {
    updateSingleScrollbar(scroller);
    nextTargets.add(scroller);
    if (scroller.firstElementChild) {
      nextTargets.add(scroller.firstElementChild);
    }
  });

  if (resizeObserver) {
    let changed = nextTargets.size !== observedTargets.size;
    if (!changed) {
      for (const el of nextTargets) {
        if (!observedTargets.has(el)) {
          changed = true;
          break;
        }
      }
    }
    if (changed) {
      resizeObserver.disconnect();
      for (const el of nextTargets) {
        resizeObserver.observe(el);
      }
      observedTargets = nextTargets;
    }
  }
}

export function isScrollbarDragging(): boolean {
  return activeDrag !== null;
}

export function isWheelScrolling(): boolean {
  return performance.now() < wheelActiveUntil;
}

export function installOverlayScrollbarGuards(
  root: HTMLElement,
  onInteractionSettled?: () => void,
): void {
  if (typeof ResizeObserver !== "undefined") {
    resizeObserver = new ResizeObserver(() => {
      const scrollers = root.querySelectorAll<HTMLElement>(".magpie-scroll");
      scrollers.forEach(updateSingleScrollbar);
    });
  }

  root.addEventListener(
    "scroll",
    (ev) => {
      const target = ev.target;
      if (
        !(target instanceof HTMLElement) ||
        !target.classList.contains("magpie-scroll")
      ) {
        return;
      }
      const cache = getScrollbarCache(target);
      if (!cache) return;
      if (cache.scrollRafId === null) {
        cache.scrollRafId = window.requestAnimationFrame(() => {
          cache.scrollRafId = null;
          if (target.isConnected) {
            updateSingleScrollbar(target);
          }
        });
      }
    },
    { capture: true, passive: true },
  );

  // Strictly `{ passive: true }` so Chromium's GPU compositor never blocks on JS during scrolling.
  root.addEventListener(
    "wheel",
    (ev) => {
      wheelActiveUntil = performance.now() + WHEEL_SETTLE_MS;
      if (wheelSettleTimer !== null) {
        window.clearTimeout(wheelSettleTimer);
      }
      wheelSettleTimer = window.setTimeout(() => {
        wheelSettleTimer = null;
        wheelActiveUntil = 0;
        onInteractionSettled?.();
      }, WHEEL_SETTLE_MS);

      const rail =
        ev.target instanceof Element
          ? ev.target.closest<HTMLElement>(".magpie-scrollbar-rail")
          : null;
      if (rail) {
        const siblingScroller =
          rail.parentElement?.querySelector<HTMLElement>(":scope > .magpie-scroll") ?? null;
        if (siblingScroller && siblingScroller.style.overflowY !== "hidden") {
          const pixelDeltaY =
            ev.deltaMode === 1
              ? ev.deltaY * 32
              : ev.deltaMode === 2
                ? ev.deltaY * 320
                : ev.deltaY;
          siblingScroller.scrollTop += pixelDeltaY;
        }
      }
    },
    { passive: true },
  );

  const endDrag = (ev?: PointerEvent) => {
    if (!activeDrag) return;
    if (ev && ev.pointerId !== activeDrag.pointerId) return;
    const { rail, pointerId } = activeDrag;
    rail.classList.remove("dragging");
    try {
      rail.releasePointerCapture(pointerId);
    } catch {
      // Ignore if already released.
    }
    activeDrag = null;
    onInteractionSettled?.();
  };

  root.addEventListener("pointerdown", (ev) => {
    const rail =
      ev.target instanceof Element
        ? ev.target.closest<HTMLElement>(".magpie-scrollbar-rail.visible")
        : null;
    if (!rail || ev.button !== 0) return;
    const scroller = rail.parentElement?.querySelector<HTMLElement>(":scope > .magpie-scroll");
    if (!scroller) return;

    const railRect = rail.getBoundingClientRect();
    const geo = computeThumbMetrics(scroller, railRect.height);
    if (!geo) return;

    ev.preventDefault();
    ev.stopPropagation();

    const localY = ev.clientY - railRect.top;
    let grabOffset: number;
    if (localY >= geo.thumbTop && localY <= geo.thumbTop + geo.thumbHeight) {
      grabOffset = localY - geo.thumbTop;
    } else {
      grabOffset = geo.thumbHeight * 0.5;
      if (geo.travel > 0.5) {
        const clamped = Math.min(geo.travel, Math.max(0, localY - grabOffset - TOP_INSET));
        const nextTop = TOP_INSET + clamped;
        const cache = getScrollbarCache(scroller);
        scroller.scrollTop = (clamped / geo.travel) * geo.maxScroll;
        if (cache) {
          applyThumbVisuals(scroller, cache, geo.thumbHeight, nextTop);
        }
      }
    }

    activeDrag = {
      scroller,
      rail,
      pointerId: ev.pointerId,
      grabOffsetInThumb: grabOffset,
    };
    rail.classList.add("dragging");
    try {
      rail.setPointerCapture(ev.pointerId);
    } catch {
      // Ignore synthetic pointer events without capture support.
    }
  });

  window.addEventListener("pointermove", (ev) => {
    if (!activeDrag || ev.pointerId !== activeDrag.pointerId) return;
    const { scroller, rail, grabOffsetInThumb } = activeDrag;
    if (!scroller.isConnected || !rail.isConnected) {
      endDrag();
      return;
    }
    const railRect = rail.getBoundingClientRect();
    const geo = computeThumbMetrics(scroller, railRect.height);
    if (!geo || geo.travel <= 0.5) return;

    const localY = ev.clientY - railRect.top;
    const clamped = Math.min(geo.travel, Math.max(0, localY - grabOffsetInThumb - TOP_INSET));
    const nextTop = TOP_INSET + clamped;
    const cache = getScrollbarCache(scroller);
    scroller.scrollTop = (clamped / geo.travel) * geo.maxScroll;
    if (cache) {
      // Update thumb transform directly from computed geometry (avoids Read-Write-Read thrashing).
      applyThumbVisuals(scroller, cache, geo.thumbHeight, nextTop);
    }
  });

  window.addEventListener("pointerup", endDrag);
  window.addEventListener("pointercancel", endDrag);
  window.addEventListener("blur", () => endDrag());
}
