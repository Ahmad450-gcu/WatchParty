import type { Room } from "./room";

export interface Env {
  ROOM: DurableObjectNamespace<Room>;
  DB: D1Database;
  LIMIT_JOIN: RateLimit;
  LIMIT_WRITE: RateLimit;
  /** Public address of this service, used in invite links. */
  PUBLIC_URL: string;
  /** The Android app's signing certificate, so that invite links open the app. */
  ANDROID_CERT?: string;
  /** Where people get the app. The invite page links to it when set. */
  DOWNLOAD_URL?: string;
  /** The newest released app. Older ones tell people about it. */
  APP_VERSION?: string;
  TOKEN_SECRET: string;
  LIVEKIT_URL: string;
  LIVEKIT_KEY: string;
  LIVEKIT_SECRET: string;
  /** Unlocks the operator API. Leave unset to switch it off. */
  OPERATOR_KEY?: string;
  /** Receives an alert for severe reports. */
  ALERT_WEBHOOK?: string;
}
