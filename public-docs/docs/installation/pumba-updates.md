---
title: Updates on the Pumba VPS
---

Pumba's host timer checks Timon's signed stable release list every six hours. It
downloads the matching amd64 package from the official GitHub release and checks
its size and SHA-256. It tests the update on an isolated copy of the database,
waits for working missions to finish, and saves production data before recreating
the Docker container. The host restores the previous data and image if the
production checks fail. This process runs without an LLM.

Open **Pumba updates** to see the running version, the last check and any release
notes that need review. When a note calls out an incompatible or manual change,
review it and enter the proposed `version` and `sha256` in
[`approved-release.json`](https://github.com/Moonatique/pumba/edit/hakuna-matata/deploy/pumba/approved-release.json)
on the production branch. The approval matches only that package. A migration
that Timon marks destructive still requires a manual deployment.

The browser reloads when the Pumba updates page sees a new running version. On
the VPS, inspect the timer and job with
`systemctl list-timers pumba-update.timer` and `journalctl -u pumba-update.service`.
