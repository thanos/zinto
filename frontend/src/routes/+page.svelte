<script lang="ts">
  import { createZinto, defaultTransport } from '$lib/zinto';

  const api = createZinto(defaultTransport());

  let pingResult = '';
  let echoIn = 'hello from svelte';
  let echoResult = '';
  let err = '';

  async function doPing() {
    err = '';
    try {
      pingResult = await api.ping();
    } catch (e: any) {
      err = e?.message ?? String(e);
    }
  }

  async function doEcho() {
    err = '';
    try {
      echoResult = await api.echo(echoIn);
    } catch (e: any) {
      err = e?.message ?? String(e);
    }
  }
</script>

<main style="font-family: system-ui; padding: 24px; max-width: 820px;">
  <h1 style="margin: 0 0 8px;">Zinto</h1>
  <p style="margin: 0 0 24px; opacity: 0.8;">
    Minimal SvelteKit UI wired to the JSON IPC bridge.
  </p>

  <section style="display: grid; gap: 16px;">
    <div style="display: flex; gap: 12px; align-items: center;">
      <button on:click={doPing}>ping</button>
      <div>result: <code>{pingResult}</code></div>
    </div>

    <div style="display: flex; gap: 12px; align-items: center;">
      <input bind:value={echoIn} style="flex: 1; padding: 6px 8px;" />
      <button on:click={doEcho}>echo</button>
    </div>
    <div>result: <code>{echoResult}</code></div>

    {#if err}
      <pre style="color: #b00020; white-space: pre-wrap;">{err}</pre>
    {/if}
  </section>
</main>

