import { InvokeCommand, LambdaClient, waitUntilPublishedVersionActive } from '@aws-sdk/client-lambda';
import { probe, verdict } from './judge.mjs';

const lambda = new LambdaClient({});

// phase "smoke": call the new version directly. phase "canary": call the live alias and judge only the new version.
export const handler = async ({ phase, version }) => {
  // A version that was just published is Pending for a few seconds
  await waitUntilPublishedVersionActive({ client: lambda, maxWaitTime: 60 }, { FunctionName: process.env.TARGET, Qualifier: version });
  const qualifier = phase === 'smoke' ? version : 'live';
  const invoke = async () => {
    const r = await lambda.send(new InvokeCommand({ FunctionName: process.env.TARGET, Qualifier: qualifier }));
    return { version: r.ExecutedVersion, failed: Boolean(r.FunctionError) };
  };
  const result = await probe(invoke, { samples: phase === 'smoke' ? 10 : 100, candidate: version });
  return { ...result, healthy: verdict(result) };
};
