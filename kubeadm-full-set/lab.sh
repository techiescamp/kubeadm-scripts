#!/usr/bin/env bash
#
# One-click kubeadm lab.
#
#   ./lab.sh up        refresh versions, build the 3-node cluster, verify it, print timings
#   ./lab.sh down      delete the cluster (VMs, admin.conf, join.sh). The box image stays cached.
#   ./lab.sh status    show the VMs and, if running, the nodes
#   ./lab.sh versions  refresh versions.env to the latest stable releases only
#   ./lab.sh run CMD   build the cluster, run CMD with KUBECONFIG set, then always delete it
#
# Environment:
#   LAB_PIN=1          keep versions.env as it is (no refresh)
#   LAB_KEEP=1         with `run`: keep the cluster after CMD finishes

set -euo pipefail

LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$LAB_DIR"

VERSIONS_FILE="$LAB_DIR/versions.env"
TIMINGS_FILE="$LAB_DIR/last-run-timings.txt"
VM_NAMES=(kubeadm-control-plane kubeadm-node01 kubeadm-node02)

log() { printf '\n[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

fmt_secs() { printf '%dm %02ds' $(($1 / 60)) $(($1 % 60)); }

preflight() {
    command -v vagrant >/dev/null || die "vagrant is not installed (brew install --cask vagrant)"
    command -v VBoxManage >/dev/null || die "VirtualBox is not installed (brew install --cask virtualbox)"
    command -v kubectl >/dev/null || echo "WARN: kubectl not found on host; verification will run inside the VM"

    # VirtualBox keeps registry entries for VMs whose files were deleted by hand.
    # An entry with one of our VM names blocks `vagrant up`, so drop those stale entries.
    # Only entries whose .vbox file no longer exists are removed.
    local uuid cfg name
    while read -r uuid; do
        cfg="$(VBoxManage list vms -l 2>/dev/null | awk -v u="$uuid" '
            /^UUID:/ {cur=$2}
            /^Config file:/ && cur==u {sub(/^Config file:[ ]+/, ""); print; exit}')"
        for name in "${VM_NAMES[@]}"; do
            if [[ "$cfg" == *"/$name/"* && ! -f "$cfg" ]]; then
                echo "Removing stale VirtualBox entry for $name ($uuid)"
                VBoxManage unregistervm "$uuid" >/dev/null 2>&1 || true
            fi
        done
    done < <(VBoxManage list vms | awk '/<inaccessible>/ {gsub(/[{}]/,"",$2); print $2}')
}

latest_github_tag() {
    curl -fsSL --max-time 15 "https://api.github.com/repos/$1/releases/latest" 2>/dev/null |
        awk -F'"' '/"tag_name"/ {print $4; exit}' || true
}

refresh_versions() {
    if [[ "${LAB_PIN:-0}" == "1" ]]; then
        log "LAB_PIN=1: keeping versions.env as is"
        return
    fi
    log "Checking latest stable versions"
    # shellcheck source=/dev/null
    source "$VERSIONS_FILE"

    local k8s_full k8s_minor pkg crio_minor crictl calico ms
    k8s_full="$(curl -fsSL --max-time 15 https://dl.k8s.io/release/stable.txt || true)"
    if [[ "$k8s_full" =~ ^v1\.[0-9]+\.[0-9]+$ ]]; then
        k8s_minor="${k8s_full%.*}"
        pkg="$(curl -fsSL --max-time 20 "https://pkgs.k8s.io/core:/stable:/${k8s_minor}/deb/Packages" 2>/dev/null |
            awk '/^Package: kubeadm$/ {f=1; next} f && /^Version:/ {print $2; f=0}' | sort -V | tail -1 || true)"
        if [[ -n "$pkg" ]]; then
            KUBERNETES_VERSION="$k8s_minor"
            KUBERNETES_INSTALL_VERSION="$pkg"
        fi
    fi

    # CRI-O: same minor as Kubernetes if its stable repo exists, else step back one minor at a time.
    local minor="${KUBERNETES_VERSION#v1.}" i code
    for ((i = minor; i >= minor - 2; i--)); do
        code="$(curl -sL -o /dev/null -w '%{http_code}' --max-time 15 \
            "https://download.opensuse.org/repositories/isv:/cri-o:/stable:/v1.${i}/deb/Release.key" || true)"
        if [[ "$code" == "200" ]]; then crio_minor="v1.${i}"; break; fi
    done
    [[ -n "${crio_minor:-}" ]] && CRIO_VERSION="$crio_minor"

    crictl="$(latest_github_tag kubernetes-sigs/cri-tools)"; [[ -n "$crictl" ]] && CRICTL_VERSION="$crictl"
    calico="$(latest_github_tag projectcalico/calico)";      [[ -n "$calico" ]] && CALICO_VERSION="$calico"
    ms="$(latest_github_tag kubernetes-sigs/metrics-server)"; [[ -n "$ms" ]] && METRICS_SERVER_VERSION="$ms"

    cat >"$VERSIONS_FILE" <<EOF
# Component versions used by the one-click kubeadm lab.
# \`./lab.sh up\` refreshes this file to the latest stable releases before it
# builds the cluster (set LAB_PIN=1 to keep these exact values).
# Last refreshed: $(date +%Y-%m-%d)

# Kubernetes (kubeadm, kubelet, kubectl)
KUBERNETES_VERSION="${KUBERNETES_VERSION}"
KUBERNETES_INSTALL_VERSION="${KUBERNETES_INSTALL_VERSION}"

# Container runtime. CRI-O follows the Kubernetes minor version. When the
# matching CRI-O stable repo is not published yet, the newest published one is used.
CRIO_VERSION="${CRIO_VERSION}"
CRICTL_VERSION="${CRICTL_VERSION}"

# Network plugin
CALICO_VERSION="${CALICO_VERSION}"

# Metrics server
METRICS_SERVER_VERSION="${METRICS_SERVER_VERSION}"
EOF
    grep -E '^[A-Z_]+=' "$VERSIONS_FILE"
}

kc() {
    if command -v kubectl >/dev/null; then
        KUBECONFIG="$LAB_DIR/admin.conf" kubectl "$@"
    else
        vagrant ssh control-plane -c "kubectl $*" 2>/dev/null
    fi
}

verify() {
    log "Waiting for all 3 nodes to be Ready"
    kc wait --for=condition=Ready node --all --timeout=300s
    log "Waiting for system pods"
    kc -n kube-system rollout status deployment/coredns --timeout=300s
    kc -n kube-system rollout status deployment/metrics-server --timeout=300s
    kc -n calico-system rollout status daemonset/calico-node --timeout=300s
    log "Waiting for metrics API (kubectl top)"
    local i
    for i in $(seq 1 30); do
        if kc top nodes >/dev/null 2>&1; then break; fi
        sleep 10
    done
    kc get nodes -o wide
    kc top nodes || echo "WARN: metrics not ready yet"
}

cmd_up() {
    local t0 t1 t2 t3 t4
    t0=$(date +%s)
    preflight
    refresh_versions
    t1=$(date +%s)

    rm -f admin.conf join.sh
    log "Creating VMs and installing Kubernetes (vagrant up)"
    vagrant up
    t2=$(date +%s)

    verify
    t3=$(date +%s)

    # shellcheck source=/dev/null
    source "$VERSIONS_FILE"
    {
        echo "kubeadm one-click lab - run on $(date '+%Y-%m-%d %H:%M %Z') on $(uname -sm)"
        echo "Kubernetes ${KUBERNETES_INSTALL_VERSION} | CRI-O ${CRIO_VERSION} | crictl ${CRICTL_VERSION} | Calico ${CALICO_VERSION} | metrics-server ${METRICS_SERVER_VERSION}"
        echo "Version check:          $(fmt_secs $((t1 - t0)))"
        echo "VMs + kubeadm (vagrant): $(fmt_secs $((t2 - t1)))"
        echo "Cluster ready checks:    $(fmt_secs $((t3 - t2)))"
        echo "TOTAL (one click):       $(fmt_secs $((t3 - t0)))"
    } | tee "$TIMINGS_FILE"

    echo
    echo "Cluster is ready. Use it with:"
    echo "  export KUBECONFIG=$LAB_DIR/admin.conf"
    echo "Delete it with: $LAB_DIR/lab.sh down"
}

cmd_down() {
    local t0
    t0=$(date +%s)
    log "Deleting the cluster VMs"
    vagrant destroy -f || true
    rm -f admin.conf join.sh
    rm -rf .vagrant/machines
    echo "Cluster deleted in $(fmt_secs $(($(date +%s) - t0))). Scripts and the cached box stay on disk."
}

cmd_status() {
    vagrant status
    if [[ -f admin.conf ]]; then kc get nodes -o wide 2>/dev/null || true; fi
}

cmd_run() {
    [[ $# -gt 0 ]] || die "usage: ./lab.sh run <command...>"
    if [[ "${LAB_KEEP:-0}" != "1" ]]; then
        trap 'cmd_down' EXIT
    fi
    cmd_up
    KUBECONFIG="$LAB_DIR/admin.conf" "$@"
}

case "${1:-}" in
    up)       cmd_up ;;
    down)     cmd_down ;;
    status)   cmd_status ;;
    versions) refresh_versions ;;
    run)      shift; cmd_run "$@" ;;
    *)        sed -n '3,15p' "$0"; exit 1 ;;
esac
