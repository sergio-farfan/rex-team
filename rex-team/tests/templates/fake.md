---
name: fake
description: Test-only fake agent (reports OSC 7501 states, reads lines).
command: env REX_TEAM_STATE=@@STATE@@ REX_TEAM_EXTRA_AGENTS=bash @@HOME@@/bin/rex/tests/fake-agent.sh
---
You are a fake agent for tests.
