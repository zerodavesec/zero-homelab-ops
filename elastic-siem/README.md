# Elasticsearch and Kibana

Install Elastic 9.x using the Bash script, the Ansible playbook, or the manual steps below. Choose **one** method on a fresh server.

## OS support

| OS                                                                                                    | Supported | Tested |
| ----------------------------------------------------------------------------------------------------- | --------- | ------ |
| Ubuntu 26.04 LTS                                                                                      | Yes       | Yes    |
| Other Ubuntu releases                                                                                 | Yes       | No     |
| Debian                                                                                                | No        | No     |
| RHEL-based distributions                                                                              | No        | No     |
| This table covers these installers, not Elastic's vendor support. RPM/DNF support is not implemented. |

## Before you start

- Use a fresh server with sudo access, a stable IPv4 address and Internet access.
- Allow browser access to TCP 5601. Elasticsearch uses TCP 9200 and transport uses TCP 9300. Firewall rules are not changed.
- HTTPS is configured before Kibana's first login. The self-signed certificate will produce a browser warning.

## Bash installer

On the installation server, open the directory containing `install-elastic.sh` and run:

```bash
chmod +x install-elastic.sh
sudo ./install-elastic.sh
```

The script discovers the IP automatically, installs a single-node stack, configures HTTPS and encryption keys, enrols Kibana and checks its login page. It shows progress ticks and prints the final password once, including if a later stage fails.
Files saved in your current directory:

| File                                        | Contents                                                                                  |
| ------------------------------------------- | ----------------------------------------------------------------------------------------- |
| `results.yaml`                              | Password, URL, encryption keys, enrollment token, TLS material and enrolled configuration |
| `install-elastic.XXXXXX.log`                | Installation output and failure details                                                   |
| `install-elastic-check.XXXXXX.log`          | HTTPS-check errors; removed after success                                                 |
| These files are root-owned with mode `600`. |

## Ansible playbook

The playbook is independent: it does **not** call the Bash script. It discovers the target IP and performs the same installation using Ansible tasks. Run against one server in the `elastic` inventory group.
Install Ansible on the machine running the playbook:

```bash
sudo apt-get update
sudo apt-get install -y ansible
```

### Run locally on the installation server

From the directory containing `install-elastic.yml`:

```bash
printf '[elastic]\nlocalhost ansible_connection=local\n' > inventory-local.ini
ansible-playbook -i inventory-local.ini install-elastic.yml --ask-become-pass
```

### Run remotely

On your Ansible controller, create `inventory.ini` with your SSH connection details:

```ini
[elastic]
elastic-server ansible_host=REPLACE_WITH_SSH_HOST_OR_IP ansible_user=REPLACE_WITH_SSH_USER
```

Run from the directory containing the playbook:

```bash
ansible-playbook -i inventory.ini install-elastic.yml --ask-become-pass
```

The SSH address identifies the server to connect to; the service-binding IP is discovered automatically.

### Results

The final summary prints the URL and password once. `results.yaml` is saved in the **current directory on the machine running Ansible**, owned by that user with mode `600`. Installation-task failures are logged on the target at:

```text
/var/log/elastic-install-ansible.log
```

### Known sudo-rs issue

Ubuntu's reported `ansible-core 2.20.1-1` installation fails to recognise the sudo-rs password prompt. The underlying APT-package fix remains unresolved. Upstream `2.20.11` includes the correction, but the reported repositories offered only `2.20.1-1`.
This **temporary local workaround** was confirmed to work:

```bash
sudo ansible-playbook -i inventory-local.ini install-elastic.yml -e ansible_become=false
```

It runs Ansible as root rather than fixing password-based escalation. Do not use it as the remote-execution procedure.

## Secrets and reruns

Both automated installers stop if an Elasticsearch configuration or their destination `results.yaml` already exists. They do not resume partial installations or upgrade existing ones.
Keep results and logs private and out of version control. `results.yaml` is plaintext and may be incomplete after a failure. It is not a full Elasticsearch backup. Retain the generated encryption keys; do not regenerate them on an established installation.

## References

- [Elasticsearch installation](https://www.elastic.co/docs/deploy-manage/deploy/self-managed/install-elasticsearch-with-debian-package)
- [Kibana installation](https://www.elastic.co/docs/deploy-manage/deploy/self-managed/install-kibana-with-debian-package)
- [Kibana settings](https://www.elastic.co/docs/reference/kibana/configuration-reference/general-settings)
- [Ansible sudo-rs issue](https://github.com/ansible/ansible/issues/85837)
