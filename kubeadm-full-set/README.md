# Local kubeadm Cluster With Vagrant

This project creates a fully automated local Kubernetes cluster with kubeadm. Run one command and Vagrant will create the control plane, initialize kubeadm, install CRI-O, install Calico, deploy metrics-server and a sample app, generate the join command, and join the worker nodes.

## One-Click Lab

```sh
./lab.sh up      # refresh versions, build the 3-node cluster, verify it, print timings
./lab.sh down    # delete the cluster (the scripts and the cached box stay)
./lab.sh status  # VM state and nodes
./lab.sh run -- kubectl get nodes   # build, run a command, then always delete
```

`./lab.sh up` first refreshes `versions.env` to the latest stable releases
(set `LAB_PIN=1` to keep the pinned values). Timings of the last run are written to
`last-run-timings.txt`.

### Versions (versions.env)

| Component | Version |
| --- | --- |
| Kubernetes (kubeadm, kubelet, kubectl) | v1.38.0 (`1.38.0-1.1`) |
| CRI-O | v1.37.5 (1.38 stable repo not published yet) |
| crictl | v1.38.0 |
| Calico | v3.33.1 |
| metrics-server | v0.9.1 |

CRI-O follows the Kubernetes minor version. When the matching CRI-O stable repository
is not published yet, `lab.sh` uses the newest published one.

### Measured setup time

Tested on 2026-12-18 on a MacBook (Apple Silicon, arm64, 32 GB RAM), VirtualBox 7.2.4, Vagrant 2.4.9:

| Step | Time |
| --- | --- |
| Version check | 3 s |
| 3 VMs + kubeadm init + Calico + join (`vagrant up`) | 9 min 00 s |
| Wait for nodes, CoreDNS, Calico, metrics-server, `kubectl top` | 1 min 08 s |
| **Total, one click (`./lab.sh up`)** | **10 min 11 s** |
| Delete (`./lab.sh down`) | 7 s |

The first run on a new Mac also downloads the Ubuntu 24.04 box (about 1 minute on a fast link). Later runs reuse the cached box.

## Topology

| VM | Hostname | IP | Role | Memory | CPU |
| --- | --- | --- | --- | --- | --- |
| control-plane | control-plane-node | 10.0.0.10 | Kubernetes control plane | 4096 MB | 2 |
| node01 | node01 | 10.0.0.11 | Worker | 2048 MB | 2 |
| node02 | node02 | 10.0.0.12 | Worker | 2048 MB | 2 |

## Requirements

- Vagrant
- VirtualBox
- kubectl on your host machine, optional but recommended
- At least 8 GB free RAM

Run all Vagrant commands as your normal user. Do not use `sudo vagrant ...`.

## Start The Cluster

From this directory:

```sh
cd kubeadm-scripts/kubeadm-full-set
vagrant up
```

That command performs the full setup:

- Creates one control-plane VM and two worker VMs
- Installs CRI-O, kubelet, kubeadm, kubectl, crictl, and jq on every VM
- Runs `kubeadm init` on the control plane
- Installs Calico CNI (node IPs taken from the kubelet `--node-ip`, so the NAT NIC is never used)
- Writes `admin.conf` to this directory
- Writes `join.sh` to this directory
- Automatically joins `node01` and `node02`
- Installs metrics-server from the official release manifest (with `--kubelet-insecure-tls` for lab kubelet certs)
- Applies `../manifests/sample-app.yaml`

## Verify

Use the exported kubeconfig:

```sh
export KUBECONFIG="$(pwd)/admin.conf"
kubectl get nodes -o wide
kubectl get pods -A
kubectl get svc nginx-service
```

Expected nodes:

```text
control-plane-node   Ready
node01               Ready
node02               Ready
```

The sample app is exposed as a NodePort service on port `32000`.

## Useful Commands

SSH into a VM:

```sh
vagrant ssh control-plane
vagrant ssh node01
vagrant ssh node02
```

Check VM status:

```sh
vagrant status
```

Re-run provisioning:

```sh
vagrant provision
```

Stop the cluster:

```sh
vagrant halt
```

Destroy and rebuild from scratch:

```sh
vagrant destroy -f
rm -f admin.conf join.sh
vagrant up
```

## File Layout

- `Vagrantfile`: VM definitions, networking, shared folders, and provisioning order
- `scripts/common.sh`: packages and OS configuration used by every VM
- `lab.sh`: one-click up / down / status / run wrapper with timings
- `versions.env`: component versions, refreshed by `lab.sh`
- `scripts/control-plane.sh`: kubeadm init, Calico, metrics-server, sample app, and join command generation
- `scripts/node.sh`: waits for `join.sh` and joins each worker node
- `../manifests/sample-app.yaml`: sample nginx NodePort app

## Troubleshooting

If Vagrant reports a VirtualBox UID mismatch, stop and rerun the command without `sudo`.

If VirtualBox reports inaccessible stale VMs, remove those stale entries from VirtualBox Manager or with `VBoxManage unregistervm <uuid> --delete`, then run `vagrant up` again.

If workers do not join, check that `join.sh` exists in this directory and that the control plane is running:

```sh
vagrant status
vagrant ssh control-plane
kubectl get nodes
```
