# Gold Books

WoW Forever addon (Mainline UI, interface 16001): a net worth tracker plus an auction house ledger. The addon is the `GoldBooks/` folder.

## Rules

- Keep it simple. Use Blizzard's own APIs, templates and patterns over custom code, and nothing hacky.
- Stay standalone: no libraries beyond the ones in `GoldBooks/Libs`.
- Verify every API against `.reference/` (this client's Blizzard UI source and API dumps, git-ignored). It's a sparse git checkout: use `git -C .reference/wow-ui-source ls-tree -r --name-only HEAD` and `git show HEAD:<path>`, or the Grep tool. Never `git grep`; it hangs.
- Keep comments short and concise: one line where possible, and don't restate the code.
- Text players see should be plain English, with no jargon.
- When the saved data's shape changes, bump `DATA_VERSION` in `GoldBooks.lua` and add a migration step.
- Syntax-check with LuaJIT: `luajit -bl <file> > /dev/null`.

## Git

- Work on a branch and open a PR to `main` on GitHub (jleemur/wow-forever-gold-books). Use `gh` at `C:\Program Files\GitHub CLI\gh.exe` (it may not be on PATH).
- For new fixes and features, run `/simplify` then `/code-review` before opening the PR.
- No `Co-Authored-By` or other Claude attribution in commits or PRs.
- Bump `## Version` in `GoldBooks.toc` for each release.

## Release

Zip the `GoldBooks/` folder itself (so the zip holds `GoldBooks/...`) and upload it to CurseForge.
