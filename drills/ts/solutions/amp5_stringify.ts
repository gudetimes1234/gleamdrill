const ESCAPES: Record<string, string> = {
  '"': '\\"',
  "\\": "\\\\",
  "\b": "\\b",
  "\f": "\\f",
  "\n": "\\n",
  "\r": "\\r",
  "\t": "\\t",
};

const hex4 = (code: number) => "\\u" + code.toString(16).padStart(4, "0");

function quote(text: string): string {
  // Control characters, the two characters JSON reserves, and a surrogate
  // without its partner (which is not valid UTF-16 on its own).
  const special = /["\\\u0000-\u001f]|[\ud800-\udbff](?![\udc00-\udfff])|(?<![\ud800-\udbff])[\udc00-\udfff]/g;
  return '"' + text.replace(special, (ch) => ESCAPES[ch] ?? hex4(ch.charCodeAt(0))) + '"';
}

// Values JSON has no spelling for: left out of an object, null in an array.
const unrepresentable = (v: unknown) => v === undefined || typeof v === "function" || typeof v === "symbol";

export function stringify(value: unknown): string | undefined {
  const ancestors: object[] = [];

  function write(value: unknown, key: string): string | undefined {
    if ((value !== null && typeof value === "object") || typeof value === "bigint") {
      const toJSON = (value as { toJSON?: unknown }).toJSON;
      if (typeof toJSON === "function") value = toJSON.call(value, key);
    }
    if (value === null) return "null";
    if (unrepresentable(value)) return undefined;
    switch (typeof value) {
      case "boolean":
        return String(value);
      case "number":
        return Number.isFinite(value) ? String(value) : "null";
      case "string":
        return quote(value);
      case "bigint":
        throw new TypeError("Do not know how to serialize a BigInt");
    }

    const object = value as object;
    if (ancestors.includes(object)) throw new TypeError("Converting circular structure to JSON");
    ancestors.push(object);
    let out: string;
    if (Array.isArray(object)) {
      out = "[" + object.map((item, i) => write(item, String(i)) ?? "null").join(",") + "]";
    } else {
      const members: string[] = [];
      for (const [k, v] of Object.entries(object)) {
        const written = write(v, k);
        if (written !== undefined) members.push(quote(k) + ":" + written);
      }
      out = "{" + members.join(",") + "}";
    }
    ancestors.pop();
    return out;
  }

  return write(value, "");
}
