// Placeholder. Run `zig build codegen` to regenerate from `src/bridge.zig`.
export type ZintoError = { code: string; message: string };
export type ZintoResponse<T> =
  | { id: number; ok: true; result: T }
  | { id: number; ok: false; error: ZintoError };

export interface ZintoTransport {
  invoke(payload: string): Promise<string> | string;
}

export interface ZintoApi {
  ping(): Promise<string>;
  echo(value: string): Promise<string>;
}

export declare function createZinto(transport: ZintoTransport): ZintoApi;

