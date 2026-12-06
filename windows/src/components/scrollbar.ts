/**
 * Zero-layout-shift thin overlay scrollbar matching `MagpieScrollView.swift`
 * (`380 -> 348 px` symmetric `16 px` margins).
 *
 * - Native WebView2 scrollbars are hidden (`scrollbar-width: none`), reserving 0 px layout width.
 * - Uses `{ passive: true }` on all wheel/scroll listeners so Chromium's GPU compositor scrolls
 *   at full native frame rate with zero main-thread blocking and zero boundary hang.
 */

export function renderMagpieScroll(
  scrollKey: string,
  innerHtml: string,
): string {
  return `<div class="magpie-scroll-wrap"><div class="magpie-scroll" data-scroll-key="${scrollKey}">${innerHtml}</div><div class="magpie-scrollbar-rail" aria-hidden="true"><div class="magpie-scrollbar-thumb"></div></div></div>`;
}

const TOP_INSET = 2;
const BOTTOM_INSET = 4;
const MIN_THUMB_HEIGHT = 28;
const WHEEL_SETTLE_MS = 240;

interface ActiveDragState {
  scroller: HTMLElement;
  rail: HTMLElement;
  pointerId: number;
  grabOffsetInThumb: number;
}

let activeDrag: ActiveDragState | null = null;
let resizeObserver: ResizeObserver | null = null;
let wheelActiveUntil = 0;
let wheelSettleTimer: number | null = null;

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

export function updateSingleScrollbar(scroller: HTMLElement): void {
  const wrap = scroller.parentElement;
  if (!wrap) return;
  const rail = wrap.querySelector<HTMLElement>(":scope > .magpie-scrollbar-rail");
  const thumb = rail?.querySelector<HTMLElement>(":scope > .magpie-scrollbar-thumb");
  if (!rail || !thumb) return;

  const railH = rail.clientHeight || scroller.clientHeight;
  const geo = computeThumbMetrics(scroller, railH);
  if (!geo) {
    rail.classList.remove("visible");
    if (scroller.style.overflowY !== "hidden") {
      scroller.style.overflowY = "hidden";
    }
    if (scroller.scrollTop !== 0) {
      scroller.scrollTop = 0;
    }
    return;
  }
  if (scroller.style.overflowY !== "auto") {
    scroller.style.overflowY = "auto";
  }
  rail.classList.add("visible");
  thumb.style.height = `${geo.thumbHeight.toFixed(1)}px`;
  thumb.style.transform = `translateY(${geo.thumbTop.toFixed(1)}px)`;
}

export function syncOverlayScrollbars(root: HTMLElement): void {
  if (resizeObserver) {
    resizeObserver.disconnect();
  }
  const scrollers = root.querySelectorAll<HTMLElement>(".magpie-scroll");
  scrollers.forEach((scroller) => {
    updateSingleScrollbar(scroller);
    if (resizeObserver) {
      resizeObserver.observe(scroller);
      if (scroller.firstElementChild) {
        resizeObserver.observe(scroller.firstElementChild);
      }
    }
  });
}

export function isScrollbarDragging(): boolean {
  return activeDrag !== null;
}

export function isWheelScrolling(): boolean {
  return performance.now() < wheelActiveUntil;
}

export function installOverlayScrollbarGuards(
  root: HTMLElement,
  onWheelSettled?: () => void,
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
      if (ev.target instanceof HTMLElement && ev.target.classList.contains("magpie-scroll")) {
        updateSingleScrollbar(ev.target);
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
        onWheelSettled?.();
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
        scroller.scrollTop = (clamped / geo.travel) * geo.maxScroll;
        updateSingleScrollbar(scroller);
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
    const railRect = rail.getBoundingClientRect();
    const geo = computeThumbMetrics(scroller, railRect.height);
    if (!geo || geo.travel <= 0.5) return;

    const localY = ev.clientY - railRect.top;
    const clamped = Math.min(geo.travel, Math.max(0, localY - grabOffsetInThumb - TOP_INSET));
    scroller.scrollTop = (clamped / geo.travel) * geo.maxScroll;
    updateSingleScrollbar(scroller);
  });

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
  };

  window.addEventListener("pointerup", endDrag);
  window.addEventListener("pointercancel", endDrag);
  window.addEventListener("blur", () => endDrag());
}
