import { SignJWT } from "jose";
import type { Env } from "./env";

const encoder = new TextEncoder();

async function accessToken(env: Env, video: Record<string, unknown>, expiry: string, user?: { id: string; name: string }) {
  const token = new SignJWT({ video, ...(user ? { name: user.name } : {}) })
    .setProtectedHeader({ alg: "HS256" })
    .setIssuer(env.LIVEKIT_KEY)
    .setNotBefore("-10s")
    .setExpirationTime(expiry);
  if (user) token.setSubject(user.id);
  return token.sign(encoder.encode(env.LIVEKIT_SECRET));
}

/** Short-lived: it only needs to last long enough to connect. */
export const callToken = (env: Env, roomId: string, user: { id: string; name: string }) =>
  accessToken(env, { room: roomId, roomJoin: true, canPublish: true, canSubscribe: true, canPublishData: false }, "5m", user);

/** Best effort. The person has already lost access to the room itself. */
export async function removeFromCall(env: Env, roomId: string, userId: string): Promise<void> {
  if (!env.LIVEKIT_URL) return;
  try {
    const url = env.LIVEKIT_URL.replace(/^ws/, "http").replace(/\/$/, "");
    const response = await fetch(`${url}/twirp/livekit.RoomService/RemoveParticipant`, {
      method: "POST",
      headers: {
        authorization: `Bearer ${await accessToken(env, { room: roomId, roomAdmin: true }, "1m")}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({ room: roomId, identity: userId }),
      signal: AbortSignal.timeout(5000),
    });
    // 404 means they were not in the call.
    if (!response.ok && response.status !== 404) console.error("call removal failed", response.status);
  } catch (error) {
    console.error("call removal failed", error instanceof Error ? error.name : "unknown");
  }
}
