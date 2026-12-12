# GitHub acceptance checks

The repository contains a `policy-check` workflow and local branches for the two expected-failure pull requests. Use a GitHub account authorized to publish the repository and create branch protection.

1. Create the GitHub repository and push `main`. Confirm that `policy-check` on `main` passes.
2. Push `test/t1-no-limits` and `test/t2-run-b`. Open a draft pull request to `main` for each branch and verify the `conftest` job fails with R1 for T1 and with R1, R2, and R3 for T2. Keep these manifests out of `main`.
3. Confirm `.github/CODEOWNERS` points to a person with repository write access. Run `APPROVALS=1 bash scripts/protect-branch.sh`. A solo developer can run with `APPROVALS=0`. The script still requires a pull request and a passing, up-to-date `conftest` check.
4. Confirm the failed pull request is blocked, then close both draft pull requests. `make test-all` reads their recorded workflow runs.
5. After verifying setup from a clean clone, publish the `v1.0` release. The initial release covers the lab cluster, guardrail enforcement, latency experiment, and team audit reporting.
