import { describe, expect, it } from "vitest";
import { mask, tidy } from "../src/chat-filter";

describe("chat filter", () => {
  it("removes tricks that hide or smear text", () => {
    expect(tidy("a\u202Eb")).toBe("ab");
    expect(tidy("e" + "\u0301".repeat(50))).toBe("e" + "\u0301".repeat(4));
    expect(tidy("a\n\n\n\n\nb")).toBe("a\n\nb");
  });

  it("leaves ordinary languages untouched", () => {
    for (const text of ["\u0633\u0644\u0627\u0645\u064B", "\u0928\u092E\u0938\u094D\u0924\u0947", "caf\u00e9 1:30 $5", "\u{1F468}\u200D\u{1F469}\u200D\u{1F467}"]) {
      expect(mask(tidy(text), new Set(["badword"]))).toBe(text);
    }
  });
});
