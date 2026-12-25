import { env, runInDurableObject } from "cloudflare:test";
import { describe, expect, it } from "vitest";
import { createMediaTables, readMedia, sniff, storeMedia } from "../src/media";

const jpeg = (size: number) => {
  const bytes = new Uint8Array(size);
  bytes.set([0xff, 0xd8, 0xff]);
  return bytes;
};

describe("chat media", () => {
  it("is recognised by its contents", () => {
    const text = (value: string, at = 0) => {
      const bytes = new Uint8Array(64);
      bytes.set(new TextEncoder().encode(value), at);
      return bytes;
    };
    expect(sniff(jpeg(64))?.kind).toBe("image");
    expect(sniff(text("GIF89a"))?.kind).toBe("gif");
    expect(sniff(text("ftypM4A ", 4))?.kind).toBe("voice");
    expect(sniff(text("<svg onload="))).toBeNull();
    expect(sniff(new Uint8Array(3))).toBeNull();
  });

  it("makes room by forgetting the oldest first", async () => {
    await runInDurableObject(env.ROOM.get(env.ROOM.newUniqueId()), (_, ctx) => {
      const { sql } = ctx.storage;
      createMediaTables(sql);
      for (const id of ["a", "b", "c"]) expect(storeMedia(sql, id, "ann", jpeg(2_000_000), 5_000_000)).toBe("image");
      expect(readMedia(sql, "a")).toBeNull();
      expect(readMedia(sql, "b")?.bytes.length).toBe(2_000_000);
      expect(storeMedia(sql, "d", "ann", jpeg(3_000_001))).toBeNull();
    });
  });
});
