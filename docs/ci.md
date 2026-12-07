# GitHub validation (CI)

GitHub-hosted `ubuntu-latest` runs source validation only (`.github/workflows/validate.yml`). It never builds the box, creates VMs or runs the playbooks: the Hyper-V work needs a Windows Hyper-V host, which hosted runners do not provide (no nested virtualization). Box building and publishing live in the separate [hyperv-packer-images](https://github.com/elmi70/hyperv-packer-images) repository; see [Getting the box](image-build.md).

```mermaid
flowchart LR
 GH[GitHub repo] --> CI[GitHub-hosted validation]
 CI --> R[Pass / fail on every PR and push to main]
```

## What CI checks

`.github/workflows/validate.yml` runs on every pull request, every push to `main`, and manually:

- `yamllint` on all YAML.
- `ansible-playbook --syntax-check` on every playbook.
- Renders the kubeadm Jinja template against the example inventory and lints the output.
- `shellcheck` on the scripts in `vagrant/scripts`.
- `ruby -c` on the Vagrantfile.
- `actionlint` on the workflows.
- PSScriptAnalyzer on `powershell/` (settings in `PSScriptAnalyzerSettings.psd1`).
