# Wisecow — Containerized Kubernetes Deployment

A fortune-cookie wisdom server wrapped in a cow, deployed on Kubernetes with TLS, CI/CD, and zero-trust security.

---

## Quick Start (local)

```bash
# Install dependencies
sudo apt install -y fortune-mod fortunes cowsay netcat-openbsd

# Run
bash wisecow.sh

# Test
curl http://localhost:4499/
# or open http://localhost:4499 in a browser
```

---

## File Reference

### Application

| File | What it does |
|------|-------------|
| `wisecow.sh` | The application itself. Starts a minimal HTTP server on port **4499** using `nc` (netcat). Each request gets a fresh `fortune` quote piped through `cowsay` and returned as an HTML page. Fixed to include proper `Content-Type` and `Content-Length` headers so browsers render it correctly. |
| `Dockerfile` | Builds a container image from `ubuntu:22.04`. Installs `fortune-mod`, `fortunes`, `cowsay`, and `netcat-openbsd`. Adds `/usr/games` to `PATH` so cowsay and fortune are found. Copies `wisecow.sh`, exposes port `4499`, and sets the entrypoint. |

---

### Kubernetes Manifests (`k8s/`)

| File | What it does |
|------|-------------|
| `k8s/deployment.yaml` | Runs **2 replicas** of the wisecow container. Sets CPU/memory requests and limits. Includes TCP liveness and readiness probes on port 4499. Image tag is patched at deploy time by the CI/CD pipeline via `sed`. |
| `k8s/service.yaml` | Creates a `ClusterIP` service named `wisecow-service` that forwards port **80 → 4499** inside the cluster. The Ingress routes external traffic to this service. |
| `k8s/ingress.yaml` | Nginx Ingress that terminates **HTTPS (TLS)**. Annotations tell cert-manager to issue a Let's Encrypt certificate automatically. Forces HTTP → HTTPS redirect. Replace `wisecow.example.com` with your actual domain before deploying. |
| `k8s/cert-issuer.yaml` | Two `ClusterIssuer` resources for **cert-manager**: `letsencrypt-prod` (real certificates) and `letsencrypt-staging` (for testing, avoids rate limits). Uses HTTP-01 ACME challenge via the Nginx ingress controller. Requires cert-manager to be installed first. |
| `k8s/kubearmor-policy.yaml` | **Zero-trust security policy** (PS3). Two `KubeArmorPolicy` resources targeting `app: wisecow`. Blocks all filesystem access except `/app/`, shared libs, and `/tmp`. Whitelists only the 6 binaries the app needs (`bash`, `fortune`, `cowsay`, `nc`, `mkfifo`, `cat`/`rm`). Blocks dangerous syscalls (`ptrace`, `mount`, `clone`, `kexec_load`). Denies all network protocols except TCP and UDP. |

---

### CI/CD (`.github/workflows/`)

| File | What it does |
|------|-------------|
| `.github/workflows/ci-cd.yaml` | **Two-job GitHub Actions pipeline** triggered on every push to `main`. **Job 1 — build-and-push**: logs in to GitHub Container Registry (GHCR), builds the Docker image, tags it with the commit SHA + `latest`, and pushes it. **Job 2 — deploy**: decodes the `KUBECONFIG` secret, creates the GHCR pull secret in the cluster, uses `sed` to patch the image tag in `deployment.yaml`, applies all manifests in the right order (`cert-issuer` → `deployment` → `service` → `ingress`), waits for rollout, then prints pod/service/ingress status. |

---

### Scripts (`scripts/`)

| File | What it does |
|------|-------------|
| `scripts/system_health_monitor.sh` | **(PS2 — Objective 1)** Checks **CPU usage**, **memory usage**, **disk space** per mount point, and **process count / zombie processes**. Logs an `[ALERT]` line to console and `/var/log/system_health.log` when any metric exceeds its threshold (CPU > 80%, memory > 80%, disk > 85%, zombies > 10). Thresholds are configurable via variables at the top of the file. |
| `scripts/app_health_checker.sh` | **(PS2 — Objective 4)** Sends an HTTP request to one or more URLs and checks the response code. HTTP 2xx/3xx → `UP`; 4xx/5xx or connection failure → `DOWN`. Supports `--watch` mode to poll continuously on an interval. Logs results to `/var/log/app_health.log`. Usage: `bash scripts/app_health_checker.sh http://localhost:4499` |

---

## Deployment Guide

### Prerequisites

```bash
# cert-manager (for TLS)
kubectl apply -f https://github.com/cert-manager/cert-manager/releases/latest/download/cert-manager.yaml

# Nginx Ingress Controller
kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/controller-v1.10.0/deploy/static/provider/cloud/deploy.yaml

# KubeArmor (for zero-trust policy)
kubectl apply -f https://github.com/kubearmor/KubeArmor/releases/latest/download/kubearmor.yaml
```

### GitHub Secrets required

| Secret | Value |
|--------|-------|
| `KUBECONFIG` | Base64-encoded kubeconfig: `cat ~/.kube/config \| base64 -w0` |

### Deploy manually

```bash
# 1. Apply TLS issuers
kubectl apply -f k8s/cert-issuer.yaml

# 2. Deploy the app
kubectl apply -f k8s/deployment.yaml
kubectl apply -f k8s/service.yaml
kubectl apply -f k8s/ingress.yaml

# 3. Apply zero-trust security policy
kubectl apply -f k8s/kubearmor-policy.yaml

# 4. Check status
kubectl rollout status deployment/wisecow
kubectl get pods,svc,ingress -n default
```

### Update ingress domain

Edit `k8s/ingress.yaml` and replace `wisecow.example.com` with your actual domain in both the `tls.hosts` and `rules.host` fields.

---

## Architecture

```
Internet
   │  HTTPS (443)
   ▼
Nginx Ingress  ──── cert-manager (Let's Encrypt TLS)
   │  HTTP (80 → 4499)
   ▼
wisecow-service (ClusterIP)
   │
   ├── wisecow Pod 1 (port 4499)
   └── wisecow Pod 2 (port 4499)
         │
         └── KubeArmor (zero-trust policy enforced)
```
