// Finish. Koko eats bananas from piles at a fixed speed: each hour she picks
// one pile and eats up to speed bananas from it. minEatingSpeed(piles, h)
// returns the slowest whole speed that finishes every pile within h hours
// (h >= piles.length). This is binary search on the answer: speeds run from 1
// to the biggest pile, and if a speed is fast enough, so is every faster one.
// Fill in the two TODOs.
export function minEatingSpeed(piles, h) {
  let low = 1;
  let high = Math.max(...piles);
  while (low < high) {
    const mid = Math.floor((low + high) / 2);
    if (hours(piles, mid) <= h) {
      // TODO: mid is fast enough. Could a slower speed be too?
    } else {
      // TODO: mid is too slow.
    }
  }
  return low;
}

// A pile never shares an hour with another, so each costs ceil(pile / speed).
function hours(piles, speed) {
  return piles.reduce((total, pile) => total + Math.ceil(pile / speed), 0);
}
