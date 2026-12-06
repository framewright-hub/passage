# Security

Passage runs on your Mac. Your library, index, drafts and settings stay there. Text leaves the Mac only in these cases, each one switched on by you:

- AI helper with a provider outside your Mac: your question and the passages found for it go to that provider, after you agree once per provider.
- Find Online: the DOI, or the title, first author and year of one paper, go to Crossref.
- Update check: a request to GitHub for the latest release.
- Passage as a tool in Claude Desktop, the ChatGPT app or Codex: the passages a tool returns go to that app.

API keys are kept in the macOS Keychain. Updates are installed only when the download matches its published checksum and is signed by the same identity as the copy you run.

## Reporting a problem

Please report a security problem privately: open the repository's Security tab and choose Report a vulnerability. If that is not available, open an issue that says only that you have a security report, without details, and we will get in touch.

Please include the Passage version (Settings, About), the macOS version and the steps to reproduce. Do not attach papers you are not allowed to share.

## Checks

`passage security-selftest` runs the checks for links, server addresses, update sources, export and the MCP server. Run it after `swift build -c release` with `.build/release/passage security-selftest`.
