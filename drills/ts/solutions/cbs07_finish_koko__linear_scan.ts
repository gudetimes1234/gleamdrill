export function minEatingSpeed(piles, h) {
  const highest = Math.max(...piles);
  let speed = 1;
  while (speed < highest && hours(piles, speed) > h) speed++;
  return speed;
}

function hours(piles, speed) {
  return piles.reduce((total, pile) => total + Math.ceil(pile / speed), 0);
}
