---
name: fake
description: Test-only fake agent (reports OSC 7501 states, does what its input lines say).
command: env REX_TEAM_STATE=@@STATE@@ REX_TEAM_EXTRA_AGENTS=bash REX_TEAM_SWEEP_S=10 RT=@@RT@@ @@ROOT@@/tests/fake-agent.sh
---
You are a fake agent for tests. Report with {{rex-team}} send parent.
