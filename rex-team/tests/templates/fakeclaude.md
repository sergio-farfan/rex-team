---
name: fakeclaude
description: Test-only stand-in for Claude Code with the rex-team inbox hook (its process is named claude).
command: env REX_TEAM_STATE=@@STATE@@ REX_TEAM_TEMPLATES=@@STATE@@/templates REX_TEAM_EXTRA_AGENTS=bash REX_TEAM_SWEEP_S=10 RT=@@RT@@ bash -c "exec -a claude /bin/bash @@ROOT@@/tests/fake-claude.sh @@ROOT@@/hooks/inbox-hook"
---
You are a fake Claude Code for tests.
