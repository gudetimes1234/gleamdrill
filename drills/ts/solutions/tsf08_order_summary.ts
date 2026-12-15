export type Item = { sku: string; priceCents: number; qty: number; inStock: boolean };
export type Summary = {
  totalCents: number;
  anyOutOfStock: boolean;
  allUnderTenDollars: boolean;
  firstBulkSku: string | null;
  skus: string[];
};

// One array method per question.
export function summarize(items: Item[]): Summary {
  return {
    totalCents: items.reduce((sum, item) => sum + item.priceCents * item.qty, 0),
    anyOutOfStock: items.some((item) => !item.inStock),
    allUnderTenDollars: items.every((item) => item.priceCents < 1000),
    firstBulkSku: items.find((item) => item.qty >= 10)?.sku ?? null,
    skus: items.map((item) => item.sku),
  };
}
