# StoryForge on AWS (Lightsail + an on-demand GPU)

One small server runs the app's backend all the time; a GPU server runs dubbing and AI
sharpening and is switched on only when needed. Sarvam (speech to text) and Gemini (AI edit,
translation) stay as they are, billed to their own keys.

| Part | Where | Cost (check the console for the current price) |
|---|---|---|
| API, database, background jobs, HTTPS | Lightsail, 2 GB plan, Mumbai | about $12 a month |
| Dubbing, AI sharpening | EC2 `g4dn.xlarge` (NVIDIA T4) | about $0.55-0.60 an hour while on, plus about $5 a month for its disk |

The GPU server switches itself off after 20 idle minutes. Left on all month it would cost about
$400, so never turn that off.

## 1. Main server (Lightsail)

In the Lightsail console (region Mumbai, ap-south-1):

1. Create instance: Linux/Unix, OS only, Ubuntu 24.04 LTS, the 2 GB plan, name `storyforge`.
   Download the default SSH key and save it as `D:\storyforge\lightsail.pem`.
2. Networking tab: attach a static IP; in IPv4 Firewall add HTTP (80) and HTTPS (443).
3. Account > Advanced: enable VPC peering for Mumbai (the GPU server is reached over it).

In Supabase: Authentication > Sign In / Providers > Email: keep Email on, turn Confirm email off
(people sign up with an email and password; no emails are sent).

Then, from this computer:

```powershell
scripts\deploy-aws.ps1 -Ip <static IP>
```

It copies the secrets from the git-ignored `.env` over SSH (never through git), installs Docker,
builds and starts everything in production mode, and gets an HTTPS certificate for
`<ip-with-dashes>.sslip.io`. Run it again to deploy new code. The database password is made once
and kept in `D:\storyforge\keys\aws-server.env`; back that folder up.

Per-user limits (in `docker-compose.aws.yml`, overridable in `.env.prod`): clips up to 5 minutes,
40 clip analyses and 10 AI edits a day, 5 dubs a day, 5 minutes of AI sharpening a day.

Backups: `/srv/backups/storyforge-<date>.sql.gz`, nightly, the last 7 kept. Restore:
`gunzip -c <file> | sudo docker exec -i storyforge-ai-studio-postgres-1 psql -U storyforge storyforge`.

## 2. GPU server (EC2), optional

1. Service Quotas > Amazon EC2 > "Running On-Demand G and VT instances" (Mumbai): request 4.
   New accounts start at 0; approval can take from minutes to a day or two.
2. EC2 > Launch instance (Mumbai): name `storyforge-gpu`, AMI "Deep Learning Base OSS Nvidia
   Driver GPU AMI (Ubuntu 22.04)", type `g4dn.xlarge`, a new key pair saved as
   `D:\storyforge\gpu.pem`, 60 GB gp3. Security group: SSH from My IP, and Custom TCP 8100 from
   `172.26.0.0/16` (the Lightsail network; nothing else may reach port 8100).
3. From this computer:

```powershell
scripts\deploy-gpu.ps1 -Ip <GPU public IP>
scripts\deploy-aws.ps1 -Ip <Lightsail static IP> -GpuIp <GPU private IP, printed by the first command>
```

Using it: start `storyforge-gpu` in the EC2 console (or the AWS phone app) before dubbing or
sharpening, wait two minutes, then use the app. It stops itself 20 minutes after the last request.
The private IP stays the same across stops, so nothing needs redeploying. While it is off, dubs and
sharpening fail with "try again shortly"; everything else keeps working.

## Checks

```powershell
Invoke-RestMethod https://<ip-with-dashes>.sslip.io/api/v1/system/info
ssh -i D:\storyforge\lightsail.pem ubuntu@<ip> "cd /srv/storyforge/video_simple/storyforge-ai-studio && sudo docker compose -f docker-compose.yml -f docker-compose.prod.yml -f deploy/aws/docker-compose.aws.yml --env-file .env.prod --profile dub --profile enhance ps"
```
