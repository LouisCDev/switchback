#!/usr/bin/env node
// node src/release.mjs <label> [fail-rate]   publish a new version and watch the release
import { execFileSync } from 'node:child_process';

const [label, failRate = '0'] = process.argv.slice(2);
if (!/^[\w.-]{1,40}$/.test(label ?? '')) throw new Error('Usage: release.mjs <label> [fail-rate]');
if (!(Number(failRate) >= 0 && Number(failRate) <= 1)) throw new Error('fail-rate must be 0 to 1');

const machine = process.env.SWITCHBACK_STATE_MACHINE_ARN;
if (!machine) throw new Error('Set SWITCHBACK_STATE_MACHINE_ARN');
const region = machine.split(':')[3];
const aws = (...args) => execFileSync('aws', [...args, '--region', region, '--output', 'text'], { encoding: 'utf8' }).trim();
const fn = 'switchback-app';

aws('lambda', 'wait', 'function-updated-v2', '--function-name', fn);
aws('lambda', 'update-function-configuration', '--function-name', fn, '--environment', `Variables={RELEASE=${label},FAIL_RATE=${failRate}}`, '--query', 'FunctionName');
aws('lambda', 'wait', 'function-updated-v2', '--function-name', fn);
const version = aws('lambda', 'publish-version', '--function-name', fn, '--query', 'Version');
const execution = aws('stepfunctions', 'start-execution', '--state-machine-arn', machine, '--input', JSON.stringify({ version }), '--query', 'executionArn');
console.log(`Releasing version ${version} (${label})`);
let status = 'RUNNING';
while (status === 'RUNNING') {
  await new Promise((r) => setTimeout(r, 5000));
  status = aws('stepfunctions', 'describe-execution', '--execution-arn', execution, '--query', 'status');
}
console.log(status === 'SUCCEEDED' ? 'Promoted' : 'Rolled back');
process.exitCode = status === 'SUCCEEDED' ? 0 : 1;
