---
name: fakepaste
description: Test-only fake agent with bracketed paste on.
command: env REX_TEAM_STATE=@@STATE@@ REX_TEAM_EXTRA_AGENTS=bash REX_TEAM_SWEEP_S=10 RT=@@RT@@ PASTE=1 @@ROOT@@/tests/fake-agent.sh
---
You are a fake agent for tests, with bracketed paste on.
