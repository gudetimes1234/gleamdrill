export function minEatingSpeed(piles, h) {
  let low = 1;
  let high = Math.max(...piles);
  while (low < high) {
    const mid = Math.floor((low + high) / 2);
    if (hours(piles, mid) <= h) {
      high = mid;
    } else {
      low = mid + 1;
    }
  }
  return low;
}

// A pile never shares an hour with another, so each costs ceil(pile / speed).
function hours(piles, speed) {
  return piles.reduce((total, pile) => total + Math.ceil(pile / speed), 0);
}
