# AWS EC2 Static Website Deployment

My solution to the [EC2 Instance project on roadmap.sh](https://roadmap.sh/projects/ec2-instance), completed as part of my DevOps learning journey.

This project demonstrates how I provisioned an Ubuntu server on Amazon EC2, hosted a static website using Nginx, secured it with HTTPS, and configured automatic deployments from GitHub using AWS CodePipeline.

## Features

- Ubuntu Linux server on Amazon EC2 with a public IPv4 address.
- Default VPC and subnet, with SSH restricted to my IP and public HTTP/HTTPS access.
- SSH authentication using an EC2 key pair.
- Static HTML/CSS website served by Nginx.
- HTTPS with a Let's Encrypt public-IP certificate and tested automatic renewal.
- Continuous deployment from GitHub using CodePipeline V2, S3 and AWS Systems Manager (SSM).
- Deployment validation scripts and CloudWatch execution logs.

## Architecture

```mermaid
flowchart TD
    A[GitHub repository] --> B[AWS CodePipeline V2]
    B --> C[S3 artifact bucket]
    B --> D[AWS Systems Manager]
    D --> E[EC2 - Ubuntu]
    C -->|Download artifact| E
    E --> F[Nginx static website]
    G[Browser] -->|HTTPS| F
    B --> H[CloudWatch Logs]
    I[IAM roles] -.-> B
    I -.-> E
```

## Technologies

AWS EC2, VPC, IAM, S3, Systems Manager, CodePipeline, CloudWatch, Ubuntu, Nginx, OpenSSH, Certbot, Let's Encrypt, GitHub, HTML, CSS, Bash and YAML.

## Repository structure

```text
.
├── README.md
├── index.html
├── deployspec.yaml
├── scripts/
│   ├── before-deploy.sh
│   ├── after-deploy.sh
│   └── reload-nginx.sh
├── config/
│   └── nginx-https.conf.example
├── iam/
│   ├── ec2-artifact-access.json
│   └── codepipeline-ec2-deploy.json
├── .gitattributes
└── .gitignore
```

The IAM and Nginx files are reusable templates; replace their placeholders before applying them. AWS resources are created manually, not automatically by cloning the repository.

## How to run locally

Clone this repository using its GitHub clone URL, then open `index.html` in a browser. Alternatively, from the repository directory run:

```bash
python -m http.server 8000
```

Visit `http://localhost:8000`. Python is only needed for this optional local server.

## Deploy to AWS EC2

### 1. Launch an instance

In the AWS console, check your Free Tier plan and available credits before creating resources. Create a budget alert if available; it is not a hard spending limit.

| Setting | Configuration |
| --- | --- |
| AMI | Ubuntu Server 24.04 LTS |
| Instance type | t3.micro (check current eligibility) |
| Region used | Asia Pacific (Sydney) |
| VPC and subnet | Default |
| Public IPv4 | Enabled |
| Storage | 8 GiB gp3; delete on termination |
| Tag | `Project=StaticWebsite` |
| Key pair | RSA, `.pem` for OpenSSH |

I used `t3.micro` rather than the `t2.micro` specified in the original challenge, based on the newer AWS Free Tier options.

Configure inbound rules:

| Type | Port | Source |
| --- | --- | --- |
| SSH | 22 | My IP (IPv4 /32) |
| HTTP | 80 | Anywhere-IPv4 |
| HTTPS | 443 | Anywhere-IPv4 (for the HTTPS extension) |

### 2. Connect and install Nginx

Run from your local terminal, replacing the placeholders with your key path and instance address:

```bash
ssh -i "PATH_TO_PRIVATE_KEY.pem" ubuntu@PUBLIC_IP
```

Verify the SSH host fingerprint before accepting it. On Linux/macOS, restrict the key with `chmod 400`. On Windows use file permissions instead (see Troubleshooting).

Inside the EC2 SSH session:

```bash
sudo apt update
sudo apt upgrade -y
sudo apt install nginx -y
sudo systemctl enable --now nginx
sudo systemctl status nginx
```

From a local terminal in this repository, upload the HTML file:

```bash
scp -i "PATH_TO_PRIVATE_KEY.pem" index.html ubuntu@PUBLIC_IP:~/index.html
```

Then inside the SSH session:

```bash
sudo install -m 644 ~/index.html /var/www/html/index.html
```

Open `http://PUBLIC_IP` in a browser. The website should be displayed by Nginx.

### 3. Enable HTTPS (optional extension)

Keep port 80 accessible for HTTP verification and enable port 443. The implementation uses a public IPv4 certificate rather than a purchased domain. Install a Certbot release that supports IP certificates and the webroot authenticator (5.4 or later).

```bash
sudo snap install --classic certbot
/snap/bin/certbot --version
PUBLIC_IP=YOUR_EC2_PUBLIC_IPV4
sudo /snap/bin/certbot certonly \
  --preferred-profile shortlived \
  --webroot --webroot-path /var/www/html \
  --ip-address "$PUBLIC_IP"
sudo /snap/bin/certbot certificates
```

Copy the contents of `config/nginx-https.conf.example` into `/etc/nginx/sites-available/default` after backing up the existing file. Replace `PUBLIC_IP` with your instance address and check the actual certificate paths reported by Certbot.

```bash
sudo cp /etc/nginx/sites-available/default /etc/nginx/sites-available/default.bak
sudo nano /etc/nginx/sites-available/default
sudo nginx -t && sudo systemctl reload nginx
```

Install the provided `scripts/reload-nginx.sh` on the instance at `/etc/letsencrypt/renewal-hooks/deploy/reload-nginx.sh` and make it executable. For example, upload the script to the instance with SCP, then run:

```bash
sudo install -D -m 755 ~/reload-nginx.sh /etc/letsencrypt/renewal-hooks/deploy/reload-nginx.sh
systemctl list-timers --all | grep certbot
sudo /snap/bin/certbot renew --dry-run --run-deploy-hooks
```

Visit `https://PUBLIC_IP` and confirm HTTP redirects to HTTPS. IP certificates are short-lived (about six days); renewal requires a reachable server and the same IP. Stopping and starting an instance may change its public IP.

### 4. Configure IAM and Systems Manager

- Create an EC2 service role named `EC2-Website-Deployment-Role` with the AWS managed policy `AmazonSSMManagedInstanceCore`. Attach it using EC2 > Actions > Security > Modify IAM role.
- Verify that the SSM agent is running (`sudo snap services amazon-ssm-agent` for the Snap installation) and that the instance appears online in Systems Manager Fleet Manager. Install/start the agent if it is absent or inactive.
- After the pipeline artifact bucket is known, substitute its actual bucket name into `iam/ec2-artifact-access.json` and attach the resulting inline policy to the EC2 role. It grants read access to the artifacts only.

### 5. Configure CodePipeline V2

Create a custom pipeline in the same region as the EC2 instance.

| Setting | Value |
| --- | --- |
| Pipeline name | StaticWebsitePipeline |
| Pipeline type | V2 |
| Execution mode | Queued |
| Service role | New service role |
| Artifact store | Default S3 bucket and AWS-managed encryption |
| Source | GitHub (via GitHub App) |
| Branch | main (or your repository's actual branch) |
| Source change detection | Enabled |
| Build and test stages | Skipped for this static site |
| Deploy provider | Amazon EC2 |
| Instance type | EC2 |
| Tag key / value | Project / StaticWebsite |
| Input artifact | SourceArtifact |
| DeploySpec | deployspec.yaml |
| Target group | None |

Authorize the GitHub connection for only the intended repository. Add the EC2 deployment permissions in `iam/codepipeline-ec2-deploy.json` to the **pipeline service role**, not the EC2 instance role. Replace `REGION`, `ACCOUNT_ID` and `INSTANCE_ID` with your actual values. Keep existing pipeline permissions. The policy is scoped to this Linux instance and pipeline; no load-balancer write permissions are included.

If the simplified IAM console is unavailable but your account authorizes the IAM CLI, use CloudShell to apply the populated JSON templates (from the directory containing the files):

```bash
aws iam put-role-policy \
  --role-name EC2-Website-Deployment-Role \
  --policy-name EC2-Pipeline-Artifact-Access \
  --policy-document file://iam/ec2-artifact-access.json

aws iam put-role-policy \
  --role-name YOUR_ACTUAL_PIPELINE_SERVICE_ROLE \
  --policy-name CodePipeline-EC2-Deployment \
  --policy-document file://iam/codepipeline-ec2-deploy.json
```

Do not upgrade your account or grant administrator permissions just to run this project. If a required operation is unavailable, stop and review the plan restrictions.

### 6. Test automatic deployment

Commit a visible change to `index.html` on GitHub. The pipeline should start automatically without clicking Release change. Once the deployment succeeds, refresh the website to verify the change.

The deployment specification copies the HTML into Nginx's document root. `before-deploy.sh` checks the existing server configuration and prepares the directory. `after-deploy.sh` checks that the file exists and Nginx is running. These are basic checks, not comprehensive application tests.

## Troubleshooting and lessons learned

During the project I encountered and resolved these issues:

| Problem | Resolution |
| --- | --- |
| `chmod` not recognized | Windows PowerShell does not provide the Linux command. Use Windows file ACLs. |
| SSH connection timed out | Check instance health and security group port 22; restrict SSH to the current public IPv4 address. |
| IPv4 CIDR cannot be added to existing IPv6 rule | Replace the old SSH rule with a new IPv4 My IP rule. |
| Unprotected private key file | Restrict the key to the current Windows user with `icacls`. |
| IAM console feature unavailable | Used authorized IAM commands in AWS CloudShell. |
| Pipeline retry unavailable | Started a fresh execution with Release change. |
| `logs:PutLogEvents` denied | Added scoped CloudWatch Logs permissions to the pipeline role. |
| `ec2:DescribeInstances` denied | Added EC2 discovery and SSM deployment permissions to the pipeline role. |
| `BeforeDeploy: Script must be a file` | Added the lifecycle scripts and referenced them correctly in `deployspec.yaml`. |
| Certbot hook printed error output | Nginx printed successful configuration-test messages to stderr; the simulated renewal succeeded. |

For the Windows key permissions problem, from PowerShell in the key directory:

```powershell
icacls "YOUR_KEY.pem" /reset
icacls "YOUR_KEY.pem" /grant:r "$(whoami):(R)"
icacls "YOUR_KEY.pem" /inheritance:r
icacls "YOUR_KEY.pem"
```

Verify that unauthorized users have no access. Never upload a private key to GitHub.

A small HTML change took about 3–4 minutes to deploy because the pipeline starts an execution, stages an artifact, runs multiple SSM commands and monitors their completion.

## Project results

- Core EC2 website requirements: completed.
- HTTPS and certificate renewal dry run: completed.
- CodePipeline deployment and automatic GitHub-triggered update: successfully tested.
- Route 53 custom domain: not implemented to avoid domain registration costs.

This is a learning environment, not a production hosting service. A permanent live website URL is not guaranteed; the EC2 resources can be removed after testing to avoid ongoing costs.

## Cost and cleanup

EC2, storage, public IPv4, CodePipeline, S3 and CloudWatch can incur usage costs. Check the AWS Billing console for actual charges and credits. Free allowances and account credits depend on the plan and usage.

After saving evidence, delete the project pipeline, terminate the EC2 instance, verify its storage and IP resources have been released, and remove the project-only S3 artifacts/bucket, log group, GitHub connection and IAM roles if no longer needed. Do not delete shared resources. Stopping EC2 alone does not remove all ongoing costs.

## References

- [Roadmap.sh — EC2 Instance](https://roadmap.sh/projects/ec2-instance)
- [AWS — EC2 deployment action reference](https://docs.aws.amazon.com/codepipeline/latest/userguide/action-reference-EC2Deploy.html)
- [AWS — EC2 deployment tutorial](https://docs.aws.amazon.com/codepipeline/latest/userguide/tutorials-ec2-deploy.html)
- [Certbot documentation](https://eff-certbot.readthedocs.io/)
- [AWS Free Tier](https://aws.amazon.com/free/)
