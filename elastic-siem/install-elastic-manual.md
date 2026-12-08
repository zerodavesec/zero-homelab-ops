# Manual installation

Run these steps on the fresh installation server. Replace `<VM-IP>` with its IPv4 address. Use vim to edit the named files, then save with `:wq`.
This method keeps browser enrollment and does **not** create `results.yaml`. Record credentials in your own secure storage. It retains the original discovery settings rather than adding the automated installers' single-node configuration.

## 1. Install Elasticsearch

```bash
wget -qO - https://artifacts.elastic.co/GPG-KEY-elasticsearch \
  | sudo gpg --dearmor -o /usr/share/keyrings/elasticsearch-keyring.gpg
sudo apt-get install apt-transport-https
echo "deb [signed-by=/usr/share/keyrings/elasticsearch-keyring.gpg] https://artifacts.elastic.co/packages/9.x/apt stable main" \
  | sudo tee /etc/apt/sources.list.d/elastic-9.x.list
sudo apt-get update
sudo apt-get install elasticsearch
```

Record the `elastic` password if the installation prints one. Otherwise, use the reset fallback in step 4 after the service starts.

## 2. Configure Elasticsearch's address

Find the IPv4 address on `ens18`, or the equivalent interface:

```bash
ip -4 address show
sudo vim /etc/elasticsearch/elasticsearch.yml
```

Update existing settings rather than adding duplicates:

```yaml
network.host: <VM-IP>
transport.host: <VM-IP>
```

If an active `http.host: 0.0.0.0` exists, change it too; it overrides `network.host` for HTTP:

```yaml
http.host: <VM-IP>
```

## 3. Enable journal logging

Choose **one** option.

#### Direct edit

```bash
sudo vim /usr/lib/systemd/system/elasticsearch.service
```

Remove `--quiet` from the existing startup command, leaving **one** line:

```ini
ExecStart=/usr/share/elasticsearch/bin/systemd-entrypoint -p ${PID_DIR}/elasticsearch.pid
```

A package update may replace this edit.

#### Systemd override — recommended

```bash
sudo env SYSTEMD_EDITOR=vim systemctl edit elasticsearch.service
```

Insert this **above the comment saying edits below it will be discarded**:

```ini
[Service]
ExecStart=
ExecStart=/usr/share/elasticsearch/bin/systemd-entrypoint -p ${PID_DIR}/elasticsearch.pid
```

Keep **both** lines: the empty `ExecStart=` clears the inherited command; the second replaces it without `--quiet`. This leaves the original unit untouched and normally survives package updates.

### 4. Start and verify Elasticsearch

```bash
sudo systemctl daemon-reload
sudo systemctl enable elasticsearch.service
sudo systemctl start elasticsearch.service
sudo systemctl status elasticsearch.service
```

**Only if no password was provided, or it was lost**, generate a new one and record it:

```bash
sudo /usr/share/elasticsearch/bin/elasticsearch-reset-password -u elastic
```

Verify the connection. Curl prompts for the password:

```bash
sudo curl --cacert /etc/elasticsearch/certs/http_ca.crt \
  -u elastic "https://<VM-IP>:9200"
```

## 5. Install Kibana and create its TLS certificate

Do not start Kibana yet.

```bash
sudo apt-get install kibana openssl
sudo openssl req -x509 -newkey rsa:3072 -nodes -sha256 \
  -days 825 \
  -subj "/CN=kibana" \
  -addext "subjectAltName=IP:<VM-IP>" \
  -keyout /etc/kibana/kibana-server.key \
  -out /etc/kibana/kibana-server.crt
sudo chown root:kibana /etc/kibana/kibana-server.key /etc/kibana/kibana-server.crt
sudo chmod 640 /etc/kibana/kibana-server.key
sudo chmod 644 /etc/kibana/kibana-server.crt
```

## 6. Configure Kibana HTTPS

```bash
sudo vim /etc/kibana/kibana.yml
```

Update or uncomment these settings:

```yaml
server.host: "<VM-IP>"
server.publicBaseUrl: "https://<VM-IP>:5601"
server.ssl.enabled: true
server.ssl.certificate: /etc/kibana/kibana-server.crt
server.ssl.key: /etc/kibana/kibana-server.key
```

The public URL must not end in `/`. Update it if a reverse proxy later changes the address users access.

## 7. Start Kibana and open browser setup

```bash
sudo systemctl daemon-reload
sudo systemctl enable kibana
sudo systemctl start kibana
sudo systemctl status kibana
```

Find the setup URL and verification code. If status does not show them:

```bash
sudo journalctl -u kibana -n 50 --no-pager
```

Allow time for startup, then open the HTTPS setup URL and accept the certificate warning:

```text
https://<VM-IP>:5601/?code=<VERIFICATION-CODE>
```

## 8. Enrol Kibana and log in

```bash
sudo /usr/share/elasticsearch/bin/elasticsearch-create-enrollment-token -s kibana
```

Paste the token into the browser and click **Configure Elastic**. Tokens expire after 30 minutes. Enter the verification code if requested, then log in as `elastic` with your recorded password. HTTPS is already enabled.

## 9. Configure encryption keys

```bash
sudo /usr/share/kibana/bin/kibana-encryption-keys generate
sudo vim /etc/kibana/kibana.yml
```

Record the generated keys and append them to the configuration:

```yaml
xpack.encryptedSavedObjects.encryptionKey: "<YOUR-SAVEDOBJECTS-KEY>"
xpack.reporting.encryptionKey: "<YOUR-REPORTING-KEY>"
xpack.security.encryptionKey: "<YOUR-SECURITY-KEY>"
```

Apply the changes:

```bash
sudo systemctl restart kibana
```

Return to `https://<VM-IP>:5601`. Fleet Server, agents, reverse-proxy setup and certificate renewal are not included.
