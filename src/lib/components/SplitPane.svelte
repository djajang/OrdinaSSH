<script lang="ts">
  import type { SplitDirection, SplitNode } from "../types";
  import { sessionsStore } from "../stores/sessions.svelte";
  import TerminalView from "./TerminalView.svelte";
  import SplitPane from "./SplitPane.svelte";

  interface Props {
    tabId: string;
    node: SplitNode;
    activePaneId: string;
    isSplit: boolean;
    onRequestSplit: (direction: SplitDirection) => void;
  }

  let { tabId, node, activePaneId, isSplit, onRequestSplit }: Props = $props();

  let containerEl: HTMLDivElement | undefined = $state();
  let dragging = $state(false);

  function startResize(e: MouseEvent, branchId: string, direction: SplitDirection) {
    e.preventDefault();
    dragging = true;

    const onMove = (moveEv: MouseEvent) => {
      if (!containerEl) return;
      const rect = containerEl.getBoundingClientRect();
      const ratio =
        direction === "horizontal"
          ? (moveEv.clientX - rect.left) / rect.width
          : (moveEv.clientY - rect.top) / rect.height;
      sessionsStore.setSplitRatio(tabId, branchId, ratio);
    };

    const onUp = () => {
      dragging = false;
      window.removeEventListener("mousemove", onMove);
      window.removeEventListener("mouseup", onUp);
    };

    window.addEventListener("mousemove", onMove);
    window.addEventListener("mouseup", onUp);
  }
</script>

{#if node.type === "leaf"}
  <div class="h-full w-full overflow-hidden">
    <TerminalView
      {tabId}
      paneId={node.id}
      sessionId={node.sessionId}
      isActive={node.id === activePaneId}
      showHeader={isSplit}
      {onRequestSplit}
    />
  </div>
{:else}
  <div
    bind:this={containerEl}
    class="flex h-full w-full overflow-hidden"
    class:flex-row={node.direction === "horizontal"}
    class:flex-col={node.direction === "vertical"}
    class:select-none={dragging}
  >
    <div
      class="min-h-0 min-w-0 overflow-hidden"
      style:flex-basis={`${node.ratio * 100}%`}
      style:flex-grow="0"
      style:flex-shrink="0"
    >
      <SplitPane
        {tabId}
        node={node.first}
        {activePaneId}
        isSplit={true}
        {onRequestSplit}
      />
    </div>

    <!-- svelte-ignore a11y_no_static_element_interactions -->
    <div
      class="group flex shrink-0 items-center justify-center"
      class:w-2.5={node.direction === "horizontal"}
      class:cursor-col-resize={node.direction === "horizontal"}
      class:h-2.5={node.direction === "vertical"}
      class:cursor-row-resize={node.direction === "vertical"}
      onmousedown={(e) => startResize(e, node.id, node.direction)}
    >
      <span
        class="rounded-full transition-colors"
        class:h-10={node.direction === "horizontal"}
        class:w-1={node.direction === "horizontal"}
        class:w-10={node.direction === "vertical"}
        class:h-1={node.direction === "vertical"}
        style={dragging
          ? "background-color: var(--ord-primary);"
          : "background-color: var(--ord-outline-variant);"}
      ></span>
    </div>

    <div class="min-h-0 min-w-0 flex-1 overflow-hidden">
      <SplitPane
        {tabId}
        node={node.second}
        {activePaneId}
        isSplit={true}
        {onRequestSplit}
      />
    </div>
  </div>
{/if}
