# Changelog

## 2026-12-18 - kubeadm-full-set: Kubernetes v1.38 and one-click lab

### Changes Made:
- **Kubernetes Version**: v1.36 to v1.38.0 (`1.38.0-1.1`)
- **Container Runtime**: CRI-O v1.37.5 (newest stable repo; CRI-O v1.38 stable is not published yet, `lab.sh` switches to it once it is)
- **crictl**: v1.36.0 to v1.38.0
- **Network Plugin**: Calico v3.32.0 to v3.33.1, node IP autodetection set to the kubelet InternalIP
- **metrics-server**: v0.7.2 to v0.9.1, installed from the official release manifest
- **New `lab.sh`**: one-click `up` / `down` / `status` / `run` with timings; versions in `versions.env`, refreshed to the latest stable releases on `up`
- Node IP detection by address instead of the `eth1` name, so arm64 boxes (Apple Silicon) work
- Tested on Apple Silicon: 3 nodes Ready in 10 min 11 s, deleted in 7 s

## 2026-04-30 - Update to Kubernetes v1.36

### Changes Made:
- **Kubernetes Version**: Updated from v1.34 to v1.36
- **Container Runtime**: Switched from containerd to CRI-O v1.36
- **crictl**: Updated from v1.34.0 to v1.36.0
- **Network Plugin**: Updated Calico manifests to v3.32.0 for Kubernetes v1.36 compatibility

### Technical Details:
- **Kubernetes v1.36.0-1.1**
- **crictl v1.36.0**
- **CRI-O v1.36**
- **Calico v3.32.0**
- **runc v1.4.0**
- Updated `scripts/common.sh` with new version variables and CRI-O installation.


## 2025-11-11 - Migration to containerd

### Changes Made:
- **Kubernetes Version**: Updated from v1.30 to v1.34
- **Container Runtime**: Migrated from CRI-O to containerd
- **crictl**: Added crictl v1.34.0 with proper containerd configuration

### Technical Details:

#### Containerd Installation:
- containerd v1.7.22
- runc v1.2.2
- CNI plugins v1.6.0
- SystemdCgroup enabled for proper cgroup management

#### crictl Configuration:
- Installed crictl v1.34.0
- Configured to use containerd socket: `unix:///run/containerd/containerd.sock`
- Configuration file: `/etc/crictl.yaml`

#### Usage:
After running the setup script, you can use crictl commands:
```bash
sudo crictl ps        # List running containers
sudo crictl images    # List images
sudo crictl pods      # List pods
sudo crictl info      # Show runtime info
```

### Files Modified:
- `scripts/common.sh` - Complete rewrite of container runtime section
