export type Item = { sku: string; priceCents: number; qty: number; inStock: boolean };
export type Summary = {
  totalCents: number;
  anyOutOfStock: boolean;
  allUnderTenDollars: boolean;
  firstBulkSku: string | null;
  skus: string[];
};

// Every answer starts at its "nothing seen yet" value; one pass updates all five.
export function summarize(items: Item[]): Summary {
  let totalCents = 0;
  let anyOutOfStock = false;
  let allUnderTenDollars = true;
  let firstBulkSku: string | null = null;
  const skus: string[] = [];
  for (const item of items) {
    totalCents += item.priceCents * item.qty;
    if (!item.inStock) anyOutOfStock = true;
    if (item.priceCents >= 1000) allUnderTenDollars = false;
    if (firstBulkSku === null && item.qty >= 10) firstBulkSku = item.sku;
    skus.push(item.sku);
  }
  return { totalCents, anyOutOfStock, allUnderTenDollars, firstBulkSku, skus };
}
