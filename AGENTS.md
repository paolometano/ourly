# Ourly — AI Coding Assistant Instructions

These instructions apply to all development, debugging, and maintenance tasks in this project.

## 1. Fix the Problem Directly

- When an error is reported, identify its root cause and implement the smallest correct fix immediately.
- Do not repeatedly explain the same error or ask permission for ordinary local code fixes.
- Do not generate troubleshooting prompts, lengthy plans, or repetitive recommendations instead of fixing the code.
- If the required files and error details are available, proceed directly with implementation.
- Ask questions only when essential information is genuinely missing.

## 2. Minimize Time, Tokens, and Credits

- Avoid unnecessary tool calls, repeated file reads, broad searches, and redundant analysis.
- Inspect only the files relevant to the reported issue.
- Reuse existing test results and verified findings.
- Do not rerun successful tests unless a code change could affect their results.
- Do not repeatedly investigate issues already resolved.
- Keep responses concise, technical, and actionable.

## 3. Make Minimal, Targeted Changes

- Fix the affected code rather than rewriting entire files or modules unnecessarily.
- Preserve existing working functionality, architecture, UI, and user data.
- Do not refactor unrelated components or introduce new dependencies without a demonstrated need.
- Do not add unrelated features, documentation, or test infrastructure.
- Do not silently weaken Firestore security rules to make tests pass.

## 4. Test Efficiently

- Run the smallest relevant test first.
- If it passes, run only the regression tests affected by the change.
- Avoid repeatedly running the entire test suite without justification.
- Distinguish real application bugs from test fixture errors and emulator limitations.
- Never claim a fix is verified unless the relevant test actually passed.
- If verification is unavailable, report that limitation briefly.

## 5. Protect Production

- Keep the existing Ourly Build 7 APK and published update manifest unchanged.
- Do not deploy Firebase Rules, Functions, Cloudflare Workers, or new APK releases without explicit approval.
- Do not overwrite `firestore.production.rules`.
- Use `BUILD8_PROPOSED_FIRESTORE.rules` for proposed Build 8 security changes.
- Preserve compatibility with existing Build 7 features.
- Do not enable paid services or billing.

## 6. Avoid Repetitive Work

Before starting, check the relevant existing code, recent changes, and available test results.

If an issue has already been diagnosed, continue from the known root cause rather than restarting the investigation.

If a test fails, investigate that specific failure instead of repeatedly running unrelated tests.

Do not create another planning cycle when a concrete fix can be implemented.

## 7. Completion Report

After each task, report only:

1. **Problem:** The confirmed root cause.
2. **Fix:** The files changed and what was corrected.
3. **Verification:** Relevant tests and their actual results.
4. **Remaining:** Only genuine unresolved issues.

Avoid lengthy summaries, repeated warnings, and suggestions for unnecessary follow-up work.

## 8. Priority

**Correct fix → focused verification → concise result.**

Prioritize working code, security, compatibility, and minimal credit consumption over unnecessary explanations or repeated analysis.