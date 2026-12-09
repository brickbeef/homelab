# Portfolio write-up outline

Target: a blog post and a polished README, aimed at SRE, platform and observability roles.

1. **The pitch (3 sentences).** What the lab is, that it rebuilds from one command, that it watches itself.
2. **Architecture.** The diagram, and what runs where.
3. **Infrastructure as code.** How the Ansible and Terraform split works. Show the `make up` run and the idempotent second run.
4. **Observability design.** Why these signals. The four golden signals mapped to each service. Show the dashboards.
5. **LLM observability.** What the exporter measures, why a synthetic probe, and its limits. Include a tokens/s graph over a day.
6. **Failure drills.** For each drill: what I broke, which alert fired, how long until I knew, what the telemetry showed, the fix.
7. **What I would do next.** Real request tracing, SLOs with burn-rate alerts, k3s migration, backups with restore tests.
8. **Links.** Public sanitized repo, dashboards JSON, the exporter.

Evidence to capture while building (easy to forget later):

- Terminal recording of a clean rebuild with timings
- Grafana screenshots with real data
- Alert notifications on a phone
- A git history that shows the roadmap phases landing in order
- Before and after numbers (time to rebuild, number of manual steps)
