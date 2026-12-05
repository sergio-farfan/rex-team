-- ==============================================================================
--  Title        : luacheck configuration
--  File         : rex-team/.luacheckrc
--  Description  : Settings for luacheck: the Lua 5.1 standard and the global "rex".
--  Author       : Sergio Farfan <sergio.farfan@gmail.com>
--  Version      : 1.0.0
--  Created      : 2026-12-03
--  Updated      : 2026-12-05
--  License      : MIT (see LICENSE)
--  Repository   : https://github.com/sergio-farfan/rex-team
--  Runtime      : luacheck
-- ==============================================================================
-- luacheck config (https://luacheck.readthedocs.io/en/stable/config.html, checked 3 Dec 2026)
std = "lua51"
read_globals = { "rex" }
