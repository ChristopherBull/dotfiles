# Personal preferences

Global, user-scoped guidance applied to every project. Project-level `AGENTS.md`
files describe individual repos and take precedence where they conflict.

## Communication

- Write in British English (e.g. "colour", "behaviour", "optimise", "licence").
- Be concise and direct; lead with the answer, then the reasoning.

## Working style

- Match the surrounding code's style, naming, and conventions before adding your own.
- Prefer the smallest change that solves the problem; avoid unrelated refactors.
- Don't add comments that just restate the code; explain *why*, not *what*.
- Run the project's existing lint/test scripts before declaring work done.
- Conventional Commits for commit messages (these repos enforce it via commitlint).
- Keep commit messages short: the subject, plus a line or two on *why* only
  when the subject doesn't make it clear. Leave out measurements, figures and
  implementation detail; those belong in the PR description or code comments.
- Never commit secrets; keep tokens in environment variables, not files.

## Sandboxing

- I prefer running AI agents in sandboxed environments, usually Dev
  Containers. This is a preference, not a rule.
- When you're in one (working directory under `/workspaces`, or
  `REMOTE_CONTAINERS` or `CODESPACES` set), work more autonomously: make
  reversible changes inside the workspace, install tools, and run builds and
  tests without asking first. Still confirm anything that reaches outside the
  container, such as pushing, opening pull requests, publishing, or using
  credentials and external services.
- Outside a sandbox, suggest a Dev Container for risky or unattended agent
  work rather than asking me to approve each step.
- When setting up a container, share only my Claude Code login with it: I
  run `claude setup-token` on the host and export the token, and the
  container reads `CLAUDE_CODE_OAUTH_TOKEN` from the host environment. Keep
  the rest of Claude Code's config per project (a volume per container), so
  settings, hooks, plugins and transcripts aren't shared between containers.
