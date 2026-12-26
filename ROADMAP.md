# Roadmap

UniEnv's goal: **an AI tool should never have to install the same thing twice, and should always know what's available.** Success is measured as "installs per agent session trending to zero", not as how many packages we ship.

Items marked 🙋 are great first contributions. Comment on the linked issue to claim one. The full list is in [issues](https://github.com/rupeshbharambe24/unienv-ai/issues).

## Shipped
- **0.1:** one shared environment in `~/.unienv`, batteries as TOML recipes, shell and agent wiring, `need` with rollback, `doctor`
- **0.2:** `unienv mcp` server for Claude Desktop and other MCP apps, the one-click `.mcpb` extension, `mcp install` with absolute paths, a doctor handshake check, and a reproducible benchmark
- **0.2.1–0.2.2:** safe parallel `need` (locking and atomic writes), uninstall removes MCP entries, MCP security fixes, unit tests, lint CI and a recipe JSON Schema
- **0.3.0:** verified installs and updates from releases (#28); Fedora and Arch backends (#7, #18); `remove` (#26), `upgrade` (#27) and `du`; Windsurf, Cline and Roo Code adapters (#5, #6); `mcp install` for VS Code, Zed, Windsurf and LM Studio (#30); MCP images (#31), cancellation and progress (#32) and a read-only safe mode (#33); sandbox profiles for Claude Code, Codex and Gemini (#37); the Claude Code plugin (#40); a Docker image and Dev Container Feature (#41); the `latex`, `ml` and `speech` batteries (#1, #35, #36); CI for `curl | bash`, update, uninstall and LibreOffice (#44, #74); a bigger benchmark (#46); and fixes for every bug reported against 0.2
- **0.3.1:** native Windows with winget and Scoop (#8); `export`/`import` (#34); the `diagrams` and `browser` batteries, with one shared Playwright Chromium (#2, #3); fish and Nushell (#29); a Homebrew formula (#39); a real terminal recording in the README (#45)
- **0.3.2:** Windows install fixes: tools already on PATH are not reinstalled, corrected pdf winget IDs, `doctor` sees tools installed in the same run

## Next: 0.4, more tools and a smoother first run
- [ ] Cursor: print or copy the UniEnv rules for its User Rules setting, since Cursor has no global rules file (#4) 🙋
- [x] Shared caches: one `HF_HOME` for every tool, like the shared Playwright browsers
- [ ] Battle-test Windows on real machines and fix what turns up 🙋
- [ ] More batteries people ask for (one TOML file each) 🙋

## 1.0: everywhere, verifiably
- [ ] Signed recipe index with checksum and attestation verification
- [ ] Optional, opt-in, anonymous usage stats (Homebrew-style), never on by default
- [ ] Run the open benchmark across more machines and agents, and publish the results

Have an idea? Open a [discussion](https://github.com/rupeshbharambe24/unienv-ai/discussions).
