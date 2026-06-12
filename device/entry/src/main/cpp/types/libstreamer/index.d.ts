export interface StreamerResult {
  code: number;
  message: string;
}

/**
 * Start the screen capture → H.264 → TCP pipeline. The device listens on
 * 127.0.0.1:`port`; the macOS client connects through an `hdc fport` tunnel.
 * Returns 0 on success or a negative error code.
 */
export const start: (port: number, width: number, height: number, bitrate: number, fps: number) => number;

/** Stop streaming and release capture/encoder/socket. */
export const stop: () => void;

/** Whether a client is currently connected and streaming. */
export const isStreaming: () => boolean;

/** Start the low-latency input control channel (device listens on 127.0.0.1:port). */
export const startInput: (port: number) => number;

/** Stop the input control channel and revoke injection authorization. */
export const stopInput: () => void;

/** Request system authorization to inject input (shows a one-time consent dialog). */
export const requestInputAuth: () => void;

/** Current injection authorization status: 0 unauthorized, 1 authorizing, 2 authorized. */
export const inputAuthStatus: () => number;
