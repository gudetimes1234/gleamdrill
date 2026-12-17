export function splitRuns(times, gapMs) {
  const runs = [];
  for (const time of times) {
    const current = runs.at(-1);
    if (current && time - current.at(-1) <= gapMs) current.push(time);
    else runs.push([time]);
  }
  return runs;
}
