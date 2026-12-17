export function splitRuns(times, gapMs) {
  const runs = [];
  for (let i = 0; i < times.length; i++) {
    if (i > 0 && times[i] - times[i - 1] <= gapMs) runs[runs.length - 1].push(times[i]);
    else runs.push([times[i]]);
  }
  return runs;
}
