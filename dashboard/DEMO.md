# Mac demo launchers

Open the `Demo` folder and double-click the numbered `.command` files one at a time. Start with **01 Start nginx and dashboard.command**. It opens nginx and the dashboard. Keep its Terminal window open so the dashboard stays available.

| Launcher | What to show |
| --- | --- |
| **01 Start nginx and dashboard** | The nginx welcome page, HTTP 200 in Terminal, and the worker pools. |
| **02 Baseline** | Fresh nginx measurements with no competing batch Job. |
| **03 Without guardrails** | Kyverno temporarily uses Audit mode with batch defaults disabled. The greedy Job shares the web worker. Deny and batch defaults return when the step finishes. |
| **04 With guardrails** | The same greedy Job is denied. The compliant Job goes to the batch worker. Compare the measured latency, throughput, and errors with steps 02 and 03. |
| **05 CI policy checks** | The Rego unit tests and good and bad manifest fixture checks pass. |
| **06 Audit report** | The audit reports a blocked workload under team `web` and a temporary policy finding under team `data`. It deletes the test Pod and restores Deny. |

Use the same dashboard tab during all six steps. It checks the live cluster about every two seconds. The Benchmarks panel shows the current demo session as measurements finish. Rerunning a benchmark step replaces only that scenario for the current session. Demo CSVs and raw measurements are under `results/demo/`. Your original `results/runs.csv` stays separate.

Wait for the previous step to finish before you open another. The status panel tells you whether the step is running or complete. Each numbered launcher can be rerun once the dashboard is running. Step 06 is easiest to explain after step 04 has generated a rejection.

Close the dashboard by pressing Control-C in the Terminal window opened by step 01. If the Mac or Terminal was forcibly stopped during a policy change, confirm the demo is stopped and run these commands from the project root.

```bash
export KUBECONFIG="$PWD/.kubeconfig"
make kyverno-apply
kubectl --context kind-kind -n platform get cronjob guardrails-audit
rmdir results/demo/.active
```

The benchmark launchers temporarily suspend the scheduled audit job. If a forced stop left it suspended and it was enabled before the demo, re-enable it with `kubectl --context kind-kind -n platform patch cronjob guardrails-audit --type=merge -p '{"spec":{"suspend":false}}'`.
