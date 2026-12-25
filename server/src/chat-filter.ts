/** Undoes common ways of disguising a word: accents, look-alike digits, fancy letters. */
const LOOKALIKES: Record<string, string> = { "0": "o", "1": "i", "3": "e", "4": "a", "5": "s", "7": "t", "@": "a", "$": "s" };

function plain(text: string): string {
  return text
    .normalize("NFKD")
    .replace(/\p{M}/gu, "")
    .toLowerCase()
    .replace(/[013457@$]/g, (c) => LOOKALIKES[c]!);
}

/** Keeps a message from breaking the layout or hiding text, whatever its language. */
export function tidy(text: string): string {
  return text
    .replace(/[\u202A-\u202E\u2066-\u2069]/g, "")
    .replace(/(\p{M}{4})\p{M}+/gu, "$1")
    .replace(/\n{3,}/g, "\n\n")
    .trim();
}

/** Replaces whole blocked words with stars. Parts of longer words are left alone. */
export function mask(text: string, blocked: ReadonlySet<string>): string {
  if (blocked.size === 0) return text;
  return text.replace(/[\p{L}\p{M}\p{N}@$]+/gu, (word) =>
    blocked.has(plain(word)) ? "*".repeat([...word].length) : word,
  );
}

export const normalizeTerm = plain;
