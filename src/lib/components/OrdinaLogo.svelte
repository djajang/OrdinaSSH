<script lang="ts">
  interface Props {
    size?: number;
  }

  let { size = 24 }: Props = $props();
</script>

<svg
  width={size}
  height={size}
  viewBox="0 0 64 64"
  fill="none"
  xmlns="http://www.w3.org/2000/svg"
  class="shrink-0"
>
  <defs>
    <linearGradient id="ordinaBg" x1="6" y1="6" x2="58" y2="58" gradientUnits="userSpaceOnUse">
      <stop offset="0%" stop-color="#4F46E5" />
      <stop offset="100%" stop-color="#2719B8" />
    </linearGradient>
    <linearGradient id="ordinaTeal" x1="40" y1="12" x2="52" y2="28" gradientUnits="userSpaceOnUse">
      <stop offset="0%" stop-color="#86F2E4" />
      <stop offset="100%" stop-color="#53D6C7" />
    </linearGradient>
  </defs>
  <!-- Squircle matching ordina-app logo -->
  <rect x="2" y="2" width="60" height="60" rx="18" fill="url(#ordinaBg)" />
  <!-- Open O ring -->
  <path
    d="M36 16.5C34.1 16 32 15.8 30 16C21.2 16.9 14.8 24.7 15.7 33.5C16.6 42.3 24.4 48.7 33.2 47.8C41.3 47 47.4 40.3 47.7 32.3"
    stroke="#FFFFFF"
    stroke-width="6.5"
    stroke-linecap="round"
  />
  <!-- Mint/Teal bookmark badge from ordina-app -->
  <path
    d="M41.5 13.5C41.5 12.1 42.6 11 44 11H49.5C50.9 11 52 12.1 52 13.5V26.2C52 27.1 50.9 27.6 50.2 27L46.75 24.2L43.3 27C42.6 27.6 41.5 27.1 41.5 26.2V13.5Z"
    fill="url(#ordinaTeal)"
  />
  <!-- Subtle >_ SSH prompt inside the O -->
  <path
    d="M25.5 28.5L30.5 32.5L25.5 36.5"
    stroke="#FFFFFF"
    stroke-width="3.2"
    stroke-linecap="round"
    stroke-linejoin="round"
  />
  <path
    d="M33 36.5H38"
    stroke="#86F2E4"
    stroke-width="3.2"
    stroke-linecap="round"
  />
</svg>
