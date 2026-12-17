import * as solution from "./solution";

const show = (v: unknown) => JSON.stringify(v) ?? "undefined";

// A case that throws shows the error as its actual value instead of
// stopping the whole run.
function attempt(f: () => unknown): string {
  try {
    return show(f());
  } catch (error) {
    return `threw ${error}`;
  }
}

const pen = { sku: "pen", priceCents: 150, qty: 12, inStock: true };
const mug = { sku: "mug", priceCents: 899, qty: 1, inStock: false };
const lamp = { sku: "lamp", priceCents: 2500, qty: 2, inStock: true };
const tape = { sku: "tape", priceCents: 1000, qty: 30, inStock: true };

export function run(): [string, string, string][] {
  if (typeof solution.summarize !== "function") throw new Error("__signature_mismatch__");
  const { summarize } = solution;
  return [
    [
      "an empty order",
      show({ totalCents: 0, anyOutOfStock: false, allUnderTenDollars: true, firstBulkSku: null, skus: [] }),
      attempt(() => summarize([])),
    ],
    [
      "one item",
      show({ totalCents: 1800, anyOutOfStock: false, allUnderTenDollars: true, firstBulkSku: "pen", skus: ["pen"] }),
      attempt(() => summarize([pen])),
    ],
    [
      "a mixed order",
      show({
        totalCents: 899 + 5000,
        anyOutOfStock: true,
        allUnderTenDollars: false,
        firstBulkSku: null,
        skus: ["mug", "lamp"],
      }),
      attempt(() => summarize([mug, lamp])),
    ],
    [
      "the first bulk item wins, and $10.00 is not under $10",
      show({
        totalCents: 1800 + 30000,
        anyOutOfStock: false,
        allUnderTenDollars: false,
        firstBulkSku: "tape",
        skus: ["tape", "pen"],
      }),
      attempt(() => summarize([tape, pen])),
    ],
  ];
}
