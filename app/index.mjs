// The service being released. FAIL_RATE exists to rehearse a bad release.
export const handler = async (event = {}, context = {}) => {
  if (Math.random() < Number(process.env.FAIL_RATE ?? 0)) throw new Error('release is unhealthy');
  return { ok: true, release: process.env.RELEASE ?? 'initial', version: context.functionVersion };
};
