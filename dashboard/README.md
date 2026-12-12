# Guardrails dashboard

Place this directory inside the project root, beside `Makefile` and `audit/`. In the terminal where you set up the lab, activate the existing virtual environment and start the dashboard.

```bash
source .venv/bin/activate
export KUBECONFIG="$PWD/.kubeconfig"
python -m dashboard
```

Open [the dashboard](http://127.0.0.1:8081/). The benchmark panel reads `results/runs.csv`, and the live panels read the local `kind-kind` context. To display the bundled audit sample, start it with `python -m dashboard --offline`. Use `--port 8082` to run on another port.

To demonstrate a denial, keep the dashboard server running and use a second terminal in the project root. Set the same `KUBECONFIG` and run `make admission-test`. Select **Refresh** on the dashboard, then look for the T3 Deployment under **Blocked requests**. You can expand the resource name to see the policy message.

The server binds to localhost and reads data with your local Kubernetes credentials. Stop it with Control-C.
