# Intel macOS port – evidence-based run history

This directory was reconstructed after the original development runs.

- Each historical run has its original, unmodified shell runner under `runners/`.
- Each `receipts/` entry records the observed START and STATUS from its original local TXT report, plus SHA-256 hashes of the original runner and report.
- The Git **author date** is the runner's observed START, used to order the original work chronologically.
- The Git **committer date** is the actual time the recovered Git commit was created. These commits are **not** falsely presented as having been created on the original run dates.
- Failed runs are included as failed evidence, not represented as successful features.
- Report bodies, local build products, signing material and third-party SDK sources are not committed. Report SHA-256 hashes allow verification against local `Runs/Reports` originals.
- The successful AUv2 binary and installed CLAP/AU artifacts are build outputs, not source code changes.
- These evidence commits do not imply historical source changes beyond what the individual runners actually did.
- Original pre-existing project commits remain intact. No history rewriting or push is performed by the recovery runner.
