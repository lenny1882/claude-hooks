# handoff-gate — backlog

- **1.** Replace `precompact-handoff.sh`'s gate and wake hooks with a mod's `session.compact` hook.

Next item number: 2.

---

## 1. Replace `precompact-handoff.sh`'s gate and wake hooks with a mod's `session.compact` hook

**What.** One `session.compact` hook in a mod shipped in this package. When
the handoff is out of date it returns `{ skip }` and asks the session to
write the handoff, in place of the synchronous `gate` and the `asyncRewake`
`wake`. The `/compact skip handoff` and `.nohandoff` escapes carry over.

**Why.** One hook instead of two registrations of the same script.

**To decide.** `session.compact` also fires when compaction starts at the
context limit; its `trigger` says which. Today only `manual` is gated.
Gating the automatic trigger too would stop compaction near the limit until
the handoff is written.

**To do.**
1. Find what a mod uses to wake the session with the handoff request, and
   what replaces `FALLBACK=1`'s headless Claude (`$.agent` or `$.process`).
2. `install.sh` installs the mod with `claude plugin marketplace add` and
   `claude plugin install`, as claude-mods' `id-notes` does. Installing over
   an older build deletes the script and both `PreCompact` registrations.
