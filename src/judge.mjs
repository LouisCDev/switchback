/** Invoke a target repeatedly, one at a time, and count failures of the candidate version. */
export async function probe(invoke, { samples, candidate }) {
  let seen = 0;
  let failed = 0;
  for (let i = 0; i < samples; i += 1) {
    const result = await invoke();
    if (candidate && result.version !== candidate) continue;
    seen += 1;
    if (result.failed) failed += 1;
  }
  return { seen, failed };
}

/** No evidence is not success: a candidate that was never exercised is not promoted. */
export function verdict({ seen, failed }, { maxErrorRate = 0.05, minSamples = 5 } = {}) {
  return seen >= minSamples && failed / seen <= maxErrorRate;
}
