import { SignJWT, jwtVerify } from "jose";

const encoder = new TextEncoder();
// No 0/O, 1/I/L or U: easy to read aloud and type.
const CODE_ALPHABET = "23456789ABCDEFGHJKMNPQRSTVWXYZ";

/** 128 bits of randomness, safe in links. */
export function randomId(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(16));
  return btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
}

export function randomCode(length = 8): string {
  let code = "";
  while (code.length < length) {
    for (const byte of crypto.getRandomValues(new Uint8Array(length))) {
      // Skip the tail of the byte range so every character is equally likely.
      if (byte < 240 && code.length < length) code += CODE_ALPHABET[byte % CODE_ALPHABET.length];
    }
  }
  return code;
}

export function normalizeCode(input: string): string {
  return input.toUpperCase().replace(/[^0-9A-Z]/g, "");
}

export function safeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let difference = 0;
  for (let i = 0; i < a.length; i++) difference |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return difference === 0;
}

const sign = (claims: Record<string, unknown>, subject: string, audience: string, expiry: string, secret: string) =>
  new SignJWT(claims)
    .setProtectedHeader({ alg: "HS256" })
    .setSubject(subject)
    .setAudience(audience)
    .setIssuedAt()
    .setExpirationTime(expiry)
    .sign(encoder.encode(secret));

async function verify(
  token: string,
  audience: string,
  secret: string,
): Promise<(Record<string, unknown> & { sub: string }) | null> {
  try {
    const { payload } = await jwtVerify(token, encoder.encode(secret), { audience, algorithms: ["HS256"] });
    return payload.sub ? { ...payload, sub: payload.sub } : null;
  } catch {
    return null;
  }
}

export const signSession = (userId: string, secret: string) => sign({}, userId, "session", "180d", secret);

export const verifySession = async (token: string, secret: string) =>
  (await verify(token, "session", secret))?.sub ?? null;

export const signTicket = (userId: string, name: string, roomId: string, secret: string) =>
  sign({ name, room: roomId }, userId, "socket", "60s", secret);

export async function verifyTicket(token: string, roomId: string, secret: string) {
  const payload = await verify(token, "socket", secret);
  if (!payload || payload.room !== roomId || typeof payload.name !== "string") return null;
  return { userId: payload.sub, name: payload.name };
}
