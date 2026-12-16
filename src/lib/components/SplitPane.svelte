<script lang="ts">
  import { onDestroy } from "svelte";
  import type { SplitDirection, SplitNode } from "../types";
  import { sessionsStore } from "../stores/sessions.svelte";
  import TerminalView from "./TerminalView.svelte";

  interface Props {
    tabId: string;
    node: SplitNode;
    activePaneId: string;
    isSplit: boolean;
    onRequestSplit: (direction: SplitDirection) => void;
  }

  let { tabId, node, activePaneId, isSplit, onRequestSplit }: Props = $props();

  const SPLITTER_PX = 10;

  interface AffineLen {
    pct: number; // 0..1 of root container dimension
    px: number; // pixel offset
  }

  interface AffineBox {
    left: AffineLen;
    top: AffineLen;
    width: AffineLen;
    height: AffineLen;
  }

  interface FlatPaneLayout {
    paneId: string;
    sessionId: string;
    mountOrder: number;
    cssLeft: string;
    cssTop: string;
    cssWidth: string;
    cssHeight: string;
  }

  interface FlatSplitterLayout {
    branchId: string;
    direction: SplitDirection;
    parentBox: AffineBox;
    cssLeft: string;
    cssTop: string;
    cssWidth: string;
    cssHeight: string;
  }

  function addLen(a: AffineLen, b: AffineLen): AffineLen {
    return { pct: a.pct + b.pct, px: a.px + b.px };
  }

  function scaleLen(a: AffineLen, factor: number): AffineLen {
    return { pct: a.pct * factor, px: a.px * factor };
  }

  function toCss(v: AffineLen): string {
    const pctStr = (v.pct * 100).toFixed(4);
    const pxVal = Number(v.px.toFixed(2));
    if (pxVal === 0) return `${pctStr}%`;
    if (v.pct === 0) return `${pxVal}px`;
    return pxVal >= 0
      ? `calc(${pctStr}% + ${pxVal}px)`
      : `calc(${pctStr}% - ${Math.abs(pxVal)}px)`;
  }

  function evalPx(v: AffineLen, totalPx: number): number {
    return v.pct * totalPx + v.px;
  }

  function collectFlatLayout(
    cur: SplitNode,
    box: AffineBox,
    panesOut: FlatPaneLayout[],
    splittersOut: FlatSplitterLayout[],
  ) {
    if (cur.type === "leaf") {
      panesOut.push({
        paneId: cur.id,
        sessionId: cur.sessionId,
        mountOrder: cur.mountOrder,
        cssLeft: toCss(box.left),
        cssTop: toCss(box.top),
        cssWidth: toCss(box.width),
        cssHeight: toCss(box.height),
      });
      return;
    }

    if (cur.direction === "horizontal") {
      const availW: AffineLen = {
        pct: box.width.pct,
        px: box.width.px - SPLITTER_PX,
      };
      const firstW = scaleLen(availW, cur.ratio);
      const secondW = scaleLen(availW, 1 - cur.ratio);
      const spLeft = addLen(box.left, firstW);
      const secondLeft = addLen(spLeft, { pct: 0, px: SPLITTER_PX });

      collectFlatLayout(
        cur.first,
        {
          left: box.left,
          top: box.top,
          width: firstW,
          height: box.height,
        },
        panesOut,
        splittersOut,
      );

      splittersOut.push({
        branchId: cur.id,
        direction: "horizontal",
        parentBox: box,
        cssLeft: toCss(spLeft),
        cssTop: toCss(box.top),
        cssWidth: `${SPLITTER_PX}px`,
        cssHeight: toCss(box.height),
      });

      collectFlatLayout(
        cur.second,
        {
          left: secondLeft,
          top: box.top,
          width: secondW,
          height: box.height,
        },
        panesOut,
        splittersOut,
      );
    } else {
      const availH: AffineLen = {
        pct: box.height.pct,
        px: box.height.px - SPLITTER_PX,
      };
      const firstH = scaleLen(availH, cur.ratio);
      const secondH = scaleLen(availH, 1 - cur.ratio);
      const spTop = addLen(box.top, firstH);
      const secondTop = addLen(spTop, { pct: 0, px: SPLITTER_PX });

      collectFlatLayout(
        cur.first,
        {
          left: box.left,
          top: box.top,
          width: box.width,
          height: firstH,
        },
        panesOut,
        splittersOut,
      );

      splittersOut.push({
        branchId: cur.id,
        direction: "vertical",
        parentBox: box,
        cssLeft: toCss(box.left),
        cssTop: toCss(spTop),
        cssWidth: toCss(box.width),
        cssHeight: `${SPLITTER_PX}px`,
      });

      collectFlatLayout(
        cur.second,
        {
          left: box.left,
          top: secondTop,
          width: box.width,
          height: secondH,
        },
        panesOut,
        splittersOut,
      );
    }
  }

  const layout = $derived.by(() => {
    const panes: FlatPaneLayout[] = [];
    const splitters: FlatSplitterLayout[] = [];
    collectFlatLayout(
      node,
      {
        left: { pct: 0, px: 0 },
        top: { pct: 0, px: 0 },
        width: { pct: 1, px: 0 },
        height: { pct: 1, px: 0 },
      },
      panes,
      splitters,
    );
    // Keep DOM order strictly sorted by creation mountOrder so splitting or closing
    // panes NEVER unmounts, re-parents, or reorders surviving xterm.js WebGL instances!
    panes.sort((a, b) => a.mountOrder - b.mountOrder);
    return { panes, splitters };
  });

  let containerEl: HTMLDivElement | undefined = $state();
  let draggingBranchId = $state<string | null>(null);
  let activeMoveCleanup: (() => void) | null = null;

  function startResize(e: MouseEvent, sp: FlatSplitterLayout) {
    e.preventDefault();
    activeMoveCleanup?.();
    draggingBranchId = sp.branchId;

    const onMove = (moveEv: MouseEvent) => {
      if (!containerEl) return;
      const rootRect = containerEl.getBoundingClientRect();
      let ratio: number;
      if (sp.direction === "horizontal") {
        const startPx = rootRect.left + evalPx(sp.parentBox.left, rootRect.width);
        const availPx = Math.max(
          1,
          evalPx(sp.parentBox.width, rootRect.width) - SPLITTER_PX,
        );
        ratio = (moveEv.clientX - SPLITTER_PX / 2 - startPx) / availPx;
      } else {
        const startPx = rootRect.top + evalPx(sp.parentBox.top, rootRect.height);
        const availPx = Math.max(
          1,
          evalPx(sp.parentBox.height, rootRect.height) - SPLITTER_PX,
        );
        ratio = (moveEv.clientY - SPLITTER_PX / 2 - startPx) / availPx;
      }
      sessionsStore.setSplitRatio(tabId, sp.branchId, ratio);
    };

    const cleanup = () => {
      draggingBranchId = null;
      window.removeEventListener("mousemove", onMove);
      window.removeEventListener("mouseup", cleanup);
      activeMoveCleanup = null;
    };

    activeMoveCleanup = cleanup;
    window.addEventListener("mousemove", onMove);
    window.addEventListener("mouseup", cleanup);
  }

  onDestroy(() => {
    activeMoveCleanup?.();
  });
</script>

<div
  bind:this={containerEl}
  class="relative h-full w-full overflow-hidden"
  class:select-none={draggingBranchId !== null}
>
  {#each layout.panes as pane (pane.paneId)}
    <div
      class="absolute overflow-hidden"
      class:pointer-events-none={draggingBranchId !== null}
      style:left={pane.cssLeft}
      style:top={pane.cssTop}
      style:width={pane.cssWidth}
      style:height={pane.cssHeight}
    >
      <TerminalView
        {tabId}
        paneId={pane.paneId}
        sessionId={pane.sessionId}
        isActive={pane.paneId === activePaneId}
        showHeader={isSplit}
        {onRequestSplit}
      />
    </div>
  {/each}

  {#each layout.splitters as sp (sp.branchId)}
    <!-- svelte-ignore a11y_no_static_element_interactions -->
    <div
      class="group absolute z-10 flex items-center justify-center"
      class:cursor-col-resize={sp.direction === "horizontal"}
      class:cursor-row-resize={sp.direction === "vertical"}
      style:left={sp.cssLeft}
      style:top={sp.cssTop}
      style:width={sp.cssWidth}
      style:height={sp.cssHeight}
      onmousedown={(e) => startResize(e, sp)}
    >
      <span
        class="rounded-full transition-colors"
        class:h-10={sp.direction === "horizontal"}
        class:w-1={sp.direction === "horizontal"}
        class:w-10={sp.direction === "vertical"}
        class:h-1={sp.direction === "vertical"}
        style={draggingBranchId === sp.branchId
          ? "background-color: var(--ord-primary);"
          : "background-color: var(--ord-outline-variant);"}
      ></span>
    </div>
  {/each}
</div>
