#!/usr/bin/env node
// Minimal AXI demo CLI: prints machine-readable output following AXI's
// design principles (TOON, minimal default schema, structured errors).
// Uses the actual axi-sdk-js from the cloned AXI repo.

import {
  runAxiCli,
  AxiError,
} from '../../../tools/axi/packages/axi-sdk-js/dist/index.js';

const description =
  "Minimal AXI CLI demo. Shows: machine-readable JSON output, structured errors with exit codes, ambient context, and a top-level help.";

const helloCommand = (args) => {
  let name = 'World';
  for (let i = 0; i < args.length; i++) {
    const a = args[i];
    if (a === '--name' && i + 1 < args.length) { name = args[++i]; continue; }
    if (a.startsWith('--name=')) { name = a.slice(7); continue; }
  }
  return {
    status: 'ok',
    name,
    message: `Hello, ${name}!`,
    timestamp: new Date().toISOString(),
  };
};

const failCommand = () => {
  throw new AxiError(
    'Demo failure: this is what an AXI structured error looks like',
    'DEMO_ERROR',
    [
      'axi-demo hello           # try the success path',
      'axi-demo help            # list available commands',
    ],
  );
};

const helpText = `name: axi-demo
version: 0.1.0-demo
description: ${description}
commands:
  - hello
  - fail
examples:
  - axi-demo hello           # success path
  - axi-demo hello --name=AI # success path with custom name
  - axi-demo fail            # structured error path
`;

const main = async () => {
  await runAxiCli({
    description,
    version: '0.1.0-demo',
    argv: process.argv.slice(2),
    topLevelHelp: helpText,
    home: () => ({
      name: 'axi-demo',
      version: '0.1.0-demo',
      description,
      commands: ['hello', 'fail'],
      examples: [
        'axi-demo hello',
        'axi-demo fail',
      ],
    }),
    commands: {
      hello: helloCommand,
      fail: failCommand,
    },
  });
};

main().catch((err) => {
  console.error(JSON.stringify({ status: 'error', code: 'UNEXPECTED', message: String(err) }));
  process.exit(99);
});
