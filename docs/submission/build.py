#!/usr/bin/env python3
"""Builds the course submission PDF (GroupX.pdf) from the repository's evidence.

    python3 docs/submission/build.py

Reads docs/submission/team.local.json (git-ignored: names + roll numbers),
docs/architecture.png, docs/screenshots/*, docs/evidence/*.txt and
docs/findings-report.md, writes docs/submission/<group>.html and prints it to
docs/submission/<group>.pdf with headless Chrome. Screenshots that do not exist
yet are rendered as clearly marked PENDING boxes.
"""
import html
import json
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "docs" / "submission"
SHOTS = ROOT / "docs" / "screenshots"
REPO_URL = "https://github.com/Ahmadshahzad069/taskapp-devsecops"
LIVE_URL = "http://taskapp-alb-887855420.ap-southeast-2.elb.amazonaws.com"
SONAR_URL = "https://sonarcloud.io/summary/overall?id=Ahmadshahzad069_taskapp-devsecops"
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

# (heading, [(file or None, caption)], note shown when anything is missing)
EVIDENCE = [
    ("CI workflow — every pipeline stage is a separate job",
     [("01-ci-stages-all-green.jpg", "GitHub Actions run on main: jobs 1–12 in order, each a separate job and required check")],
     "Needs SONAR_TOKEN and SNYK_TOKEN in GitHub Secrets (stages 7–8)."),
    ("A security stage failing and blocking a pull request",
     [("02-security-gate-blocked-pr.jpg", "Snyk (stage 8) fails on a vulnerable dependency; GitHub shows 'Merging is blocked'")],
     "Run after the tokens are added (demo-runbook §2)."),
    ("Branch protection settings for main",
     [("03-branch-protection.jpg", "PR + 1 approving review, stages 1–10 required, no direct or force pushes")],
     "Run scripts/protect-main.sh after the first green run."),
    ("Container registry with tagged images (immutable tags)",
     [("04-ecr-tagged-images.jpg", "ECR taskapp-api: one image tagged with the commit SHA and the semantic version v1.0.0")], ""),
    ("IAM OIDC trust policy",
     [("05-oidc-trust-policy-ci-role.jpg", "taskapp-github-ci can only be assumed by GitHub Actions on the main branch of this repository")], ""),
    ("Multi-zone setup",
     [("06-multi-az-vpc-resource-map.jpg", "VPC resource map: public, app and data subnets in ap-southeast-2a and 2b"),
      ("06-multi-az-subnet-cidrs.jpg", "The six /24 subnets and their CIDR ranges"),
      ("06-alb-two-azs.jpg", "Internet-facing ALB in both Availability Zones"),
      ("06-alb-path-routing-healthy-targets.jpg", "Listener rules: /api/* → api target group, default → web; 2/2 healthy targets each")], ""),
    ("Failure recovery — instance terminated under traffic",
     [("07-chaos-asg-replacement.jpg", "ASG activity: terminated instance taken out of service and replaced automatically")], ""),
    ("Load test — scale-out and scale-in",
     [("08-scale-out-and-scale-in-activity.jpg", "Target tracking scaled 2 → 3 → 4 under load and back 4 → 3 → 2 afterwards"),
      ("08-dashboard-during-load-test.jpg", "CloudWatch during the k6 test: request rate, latency, CPU, memory, instances")], ""),
    ("A commit deployed automatically, and a rollback",
     [("09-auto-deploy-run.jpg", "Merge to main → stages 11–12: image pushed, rolling instance refresh, smoke test passed"),
      ("10-rollback.jpg", "Manual rollback workflow redeploying a previous image tag")],
     "Needs the pipeline green first (tokens)."),
    ("Monitoring dashboard and a fired alarm",
     [("11-alarm-fired-api-error-logs.jpg", "Alarm taskapp-api-error-logs In alarm during the deliberate database outage"),
      ("11-dashboard-incident-alarms-and-logs.jpg", "Dashboard: alarm status (5xx and error-log alarms firing) and the api error log panel"),
      ("11-dashboard-incident-top.jpg", "Dashboard: request rate, errors, latency during the incident")], ""),
    ("Additional evidence",
     [("15-sonarcloud-quality-gate-passed.jpg", "SonarCloud: quality gate passed, A ratings, 3 findings accepted with documented reasons"),
      ("14-app-live-aws.jpg", "The application served from AWS (live link)"),
      ("13-app-local.png", "The same stack running locally with docker compose up"),
      ("12-dependabot-prs.png", "Dependabot opening dependency-update pull requests")], ""),
]


def esc(text):
    return html.escape(text, quote=True)


def inline_md(text):
    text = esc(text)
    text = re.sub(r"`([^`]+)`", r"<code>\1</code>", text)
    text = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", text)
    text = re.sub(r"_([^_]+)_", r"<em>\1</em>", text)
    return text


def markdown_to_html(md):
    """Small converter for the subset used in findings-report.md."""
    out, para, table, items = [], [], [], []

    def flush():
        if para:
            out.append(f"<p>{inline_md(' '.join(para))}</p>")
            para.clear()
        if items:
            out.append("<ul>" + "".join(f"<li>{inline_md(i)}</li>" for i in items) + "</ul>")
            items.clear()
        if table:
            rows = [r for r in table if not re.fullmatch(r"\|[\s\-|]+\|", r)]
            cells = [[c.strip() for c in r.strip("|").split("|")] for r in rows]
            head = "".join(f"<th>{inline_md(c)}</th>" for c in cells[0])
            body = "".join("<tr>" + "".join(f"<td>{inline_md(c)}</td>" for c in r) + "</tr>" for r in cells[1:])
            out.append(f"<table><thead><tr>{head}</tr></thead><tbody>{body}</tbody></table>")
            table.clear()

    for line in md.splitlines():
        if line.startswith("# "):
            flush()
            continue  # the section already has a title
        if line.startswith("## "):
            flush()
            out.append(f"<h3>{inline_md(line[3:])}</h3>")
        elif line.startswith("|"):
            if para or items:
                flush()
            table.append(line)
        elif line.startswith("- "):
            if para or table:
                flush()
            items.append(line[2:])
        elif line.startswith("  ") and items:
            items[-1] += " " + line.strip()
        elif not line.strip():
            flush()
        else:
            if table or items:
                flush()
            para.append(line.strip())
    flush()
    return "\n".join(out)


def figure(name, caption):
    path = SHOTS / name
    if path.exists():
        return (f'<figure><img src="{path.as_uri()}" alt="{esc(caption)}">'
                f"<figcaption>{esc(caption)}</figcaption></figure>")
    return (f'<figure class="pending"><div>PENDING — screenshot <code>{esc(name)}</code></div>'
            f"<figcaption>{esc(caption)}</figcaption></figure>")


def evidence_text(name, max_lines=6):
    path = ROOT / "docs" / "evidence" / name
    if not path.exists():
        return ""
    lines = [l for l in path.read_text().splitlines() if l.strip()][-max_lines:]
    return "<pre>" + esc("\n".join(lines)) + "</pre>"


def build():
    team = json.loads((OUT / "team.local.json").read_text())
    group = team["group"]

    members = "".join(
        f"<tr><td>{esc(m['name'])}</td><td>{esc(m['roll'])}</td><td>{esc(m['github'])}</td></tr>"
        for m in team["members"])

    sections, pending = [], 0
    for i, (title, figs, note) in enumerate(EVIDENCE, start=1):
        body = "".join(figure(f, c) for f, c in figs)
        missing = [f for f, _ in figs if not (SHOTS / f).exists()]
        pending += len(missing)
        if missing and note:
            body = f'<p class="note">Pending: {esc(note)}</p>' + body
        if title.startswith("Failure recovery"):
            body += evidence_text("chaos-terminate.txt", 4)
        sections.append(f'<section class="evidence"><h3>2.{i} {esc(title)}</h3>{body}</section>')

    report = markdown_to_html((ROOT / "docs" / "findings-report.md").read_text())
    contrib = "".join(
        f"<tr><td>{esc(m['name'])}</td><td>{esc(m['roll'])}</td><td>{esc(m.get('contribution', ''))}</td></tr>"
        for m in team["members"])

    doc = f"""<!doctype html><html lang="en"><head><meta charset="utf-8"><title>{esc(group)}</title>
<style>
  @page {{ size: A4; margin: 14mm 14mm 16mm; }}
  body {{ font: 10.5pt/1.45 -apple-system, "Segoe UI", Helvetica, Arial, sans-serif; color: #1f2328; }}
  h1 {{ font-size: 22pt; margin: 0 0 4px; }} h2 {{ font-size: 15pt; margin: 18px 0 8px; border-bottom: 2px solid #d0d7de; padding-bottom: 4px; }}
  h3 {{ font-size: 11.5pt; margin: 12px 0 6px; }}
  table {{ border-collapse: collapse; width: 100%; margin: 6px 0 10px; font-size: 9.5pt; }}
  th, td {{ border: 1px solid #d0d7de; padding: 4px 6px; text-align: left; vertical-align: top; }}
  th {{ background: #f6f8fa; }}
  code {{ font: 9pt ui-monospace, Menlo, monospace; background: #f6f8fa; padding: 0 3px; border-radius: 3px; }}
  pre {{ font: 8.5pt ui-monospace, Menlo, monospace; background: #f6f8fa; padding: 6px 8px; border-radius: 4px; white-space: pre-wrap; }}
  a {{ color: #0969da; }}
  .page {{ page-break-after: always; }}
  .subtitle {{ color: #57606a; font-size: 12pt; margin-bottom: 18px; }}
  .links td:first-child {{ width: 26%; font-weight: 600; }}
  figure {{ margin: 6px 0 12px; page-break-inside: avoid; }}
  figure img {{ width: 100%; border: 1px solid #d0d7de; border-radius: 4px; }}
  figcaption {{ font-size: 9pt; color: #57606a; margin-top: 3px; }}
  .pending div {{ border: 2px dashed #cf222e; color: #cf222e; padding: 26px; text-align: center; font-weight: 700; border-radius: 6px; }}
  .note {{ color: #9a6700; font-size: 9.5pt; margin: 2px 0 4px; }}
  .evidence {{ page-break-inside: auto; }}
  .report {{ font-size: 9.6pt; line-height: 1.38; }} .report h3 {{ font-size: 10.5pt; margin: 8px 0 3px; }}
  .report p, .report ul {{ margin: 3px 0 5px; }} .report table {{ font-size: 8.8pt; }}
</style></head><body>

<div class="page">
  <h1>DevOps Final Project — TaskApp</h1>
  <div class="subtitle">{esc(group)} · containerised microservices on AWS with a 12-stage DevSecOps pipeline</div>
  <h2>Group members</h2>
  <table><thead><tr><th>Name</th><th>Roll number</th><th>GitHub</th></tr></thead><tbody>{members}</tbody></table>
  <h2>Links</h2>
  <table class="links">
    <tr><td>GitHub repository</td><td><a href="{REPO_URL}">{REPO_URL}</a></td></tr>
    <tr><td>Live application</td><td><a href="{LIVE_URL}">{LIVE_URL}</a></td></tr>
    <tr><td>SonarCloud project</td><td><a href="{SONAR_URL}">{SONAR_URL}</a></td></tr>
  </table>
  <h2>Contents</h2>
  <ol><li>Architecture diagram</li><li>Proof of deployment (repository and screenshots)</li><li>Live link</li><li>Findings report and contributions</li></ol>
</div>

<div class="page">
  <h2>1. Architecture diagram</h2>
  <figure><img src="{(ROOT / 'docs' / 'architecture.png').as_uri()}" alt="Architecture diagram"></figure>
  <p>A user request reaches the internet-facing Application Load Balancer in the public subnets of two
  Availability Zones. The ALB routes <code>/api/*</code> to the api target group (port 3000) and everything else
  to the web target group (port 8080); both target groups contain every instance of the Auto Scaling Group
  in the private app subnets. The api connects over TLS to Amazon RDS PostgreSQL in the isolated data subnets.
  Instances pull images from ECR and read their release (image tags, compose file) from SSM Parameter Store
  and database credentials from Secrets Manager through the NAT gateway. The 12-stage GitHub Actions
  pipeline pushes images with the CI role and deploys with the deploy role, both assumed through GitHub OIDC;
  logs and metrics go to CloudWatch, whose alarms notify the group through SNS.</p>
</div>

<h2>2. Proof of deployment</h2>
<p><strong>Repository:</strong> <a href="{REPO_URL}">{REPO_URL}</a> — workflow files in <code>.github/workflows/</code>,
Dockerfiles in <code>services/*/Dockerfile</code>, <code>docker-compose.yml</code> and <code>docker-compose.prod.yml</code>,
shell scripts in <code>scripts/</code>, infrastructure in <code>infra/</code>, and <code>SECURITY.md</code>.</p>
{''.join(sections)}

<div class="page"></div>
<h2>3. Live link</h2>
<p style="font-size:13pt"><a href="{LIVE_URL}">{LIVE_URL}</a></p>
<p>Region ap-southeast-2 (Sydney). The deployment stays up until grading is complete.</p>

<div class="page"></div>
<section class="report">
<h2>4. Findings report</h2>
{report}
<h3>Contributions</h3>
<table><thead><tr><th>Name</th><th>Roll number</th><th>Contributions</th></tr></thead><tbody>{contrib}</tbody></table>
</section>
</body></html>"""

    html_path = OUT / f"{group}.html"
    pdf_path = OUT / f"{group}.pdf"
    html_path.write_text(doc)
    if not Path(CHROME).exists():
        sys.exit(f"Chrome not found at {CHROME}; open {html_path} and print to PDF manually")
    profile = OUT / ".chrome-profile"
    subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--no-pdf-header-footer",
                    f"--user-data-dir={profile}", "--allow-file-access-from-files",
                    f"--print-to-pdf={pdf_path}", html_path.as_uri()],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    shutil.rmtree(profile, ignore_errors=True)
    print(f"wrote {pdf_path} ({pdf_path.stat().st_size // 1024} KB), {pending} screenshot(s) pending")


if __name__ == "__main__":
    build()
