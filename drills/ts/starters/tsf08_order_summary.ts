export type Item = { sku: string; priceCents: number; qty: number; inStock: boolean };
export type Summary = {
  totalCents: number;
  anyOutOfStock: boolean;
  allUnderTenDollars: boolean;
  firstBulkSku: string | null;
  skus: string[];
};

// Practise: reduce, some, every, find (with ?. and ??), and map.
export function summarize(items: Item[]): Summary {
  // todo
  return { totalCents: 0, anyOutOfStock: false, allUnderTenDollars: false, firstBulkSku: null, skus: [] };
}
