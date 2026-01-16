import type { ZintoApi, ZintoResponse, ZintoTransport } from './api';

let nextId = 1;

function isPromise<T>(v: unknown): v is Promise<T> {
  return typeof (v as any)?.then === 'function';
}

async function invoke<T>(transport: ZintoTransport, cmd: string, args?: unknown): Promise<T> {
  const id = nextId++;
  const payload = JSON.stringify({ id, cmd, args });
  const raw = transport.invoke(payload);
  const resText = isPromise<string>(raw) ? await raw : raw;
  const res = JSON.parse(resText) as ZintoResponse<T>;
  if (res.ok) return res.result;
  throw new Error(`${res.error.code}: ${res.error.message}`);
}

export function createZinto(transport: ZintoTransport): ZintoApi {
  // Use a Proxy so newly-added Zig commands "just work" without manual TS plumbing.
  return new Proxy(
    {},
    {
      get(_t, prop) {
        if (typeof prop !== 'string') return undefined;
        return async (...callArgs: any[]) => {
          const args = callArgs.length === 0 ? {} : { value: callArgs[0] };
          return await invoke<any>(transport, prop, args);
        };
      }
    }
  ) as unknown as ZintoApi;
}

export function defaultTransport(): ZintoTransport {
  const w = window as any;

  // Prefer an explicit injected hook if a real webview provides one.
  if (typeof w.__zinto_invoke__ === 'function') {
    return { invoke: (payload) => w.__zinto_invoke__(payload) };
  }

  // Turf bridge (used by Zinto when running via turf webview).
  // JS -> native: window.turf.send({ type: "zinto_ipc", message: "<json>" })
  // native -> JS: message type "zinto_ipc_response" with data = { ...response... }
  if (w.turf && typeof w.turf.send === 'function' && typeof w.turf.onMessage === 'function') {
    const pending = new Map<number, { resolve: (s: string) => void; reject: (e: any) => void }>();
    let hooked = false;

    function ensureHooked() {
      if (hooked) return;
      hooked = true;
      w.turf.onMessage('zinto_ipc_response', (data: any) => {
        const id = data?.id;
        if (typeof id !== 'number') return;
        const p = pending.get(id);
        if (!p) return;
        pending.delete(id);
        p.resolve(JSON.stringify(data));
      });
    }

    return {
      invoke(payload: string) {
        ensureHooked();
        const req = JSON.parse(payload) as { id: number };
        return new Promise<string>((resolve, reject) => {
          pending.set(req.id, { resolve, reject });
          try {
            w.turf.send({ type: 'zinto_ipc', data: payload });
          } catch (e) {
            pending.delete(req.id);
            reject(e);
          }
        });
      }
    };
  }

  // Common webview bridge shape: window.external.invoke(payload)
  if (w.external && typeof w.external.invoke === 'function') {
    return { invoke: (payload) => w.external.invoke(payload) };
  }

  // Dev fallback: no backend — return a mocked response.
  return {
    invoke(payload: string) {
      const req = JSON.parse(payload) as { id: number; cmd: string; args?: any };
      if (req.cmd === 'ping') return JSON.stringify({ id: req.id, ok: true, result: 'pong (mock)' });
      if (req.cmd === 'echo') return JSON.stringify({ id: req.id, ok: true, result: req.args?.value ?? '' });
      return JSON.stringify({ id: req.id, ok: false, error: { code: 'NoBackend', message: 'No backend transport available' } });
    }
  };
}

