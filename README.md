# Deploy and Host SonarQube on Railway

[![Deploy on Railway](https://railway.com/button.svg)](https://railway.com/deploy/sonarqube-server?referralCode=sLjDXb&utm_medium=integration&utm_source=button&utm_campaign=sonarqube)

[SonarQube](https://github.com/SonarSource/sonarqube) Community Build is a self-hosted code quality and security server: point a scanner at a repository and it reports bugs, vulnerabilities, security hotspots, code smells, duplications and test coverage for Java, JavaScript and TypeScript, Python, C#, Go, PHP, Kotlin, Ruby and more than 20 other languages, with a quality gate that passes or fails each analysis. This template runs the official image, pinned to a release, on its own Postgres, with the admin password set before the server is reachable.

## About Hosting SonarQube

- **No default login.** SonarQube creates its admin account with the password `admin`. Here it starts on the first boot listening on localhost only, the template replaces that password with the generated `SONAR_ADMIN_PASSWORD`, and only then does SonarQube open on the public domain. Every page and API call requires signing in.
- **Two services.** SonarQube (its web server, the compute engine that processes analysis reports and an embedded Elasticsearch) and Postgres, which holds projects, issues, history, users and tokens. The search indexes and plugins you install from the Marketplace sit on a volume, so redeploys don't rebuild or lose them.
- **Sized for 2 GB.** Upstream's Java defaults need about 3 GB. The template tunes the JVMs to run an analysis of a 120,000-line project in 2 GB, and drops the file cache SonarQube leaves after starting, which Railway's memory graph would otherwise show as another gigabyte.
- **Upgrades that finish themselves.** A new SonarQube version usually needs a database migration, which normally waits for an admin to open `/setup`. The template starts it on boot.
- **A clear page instead of a crash loop.** If the database settings are wrong, Postgres doesn't answer, the admin password doesn't meet SonarQube's rules or the service has less than 2 GB of memory, the domain shows a page that says what to fix.

## Common Use Cases

- Code review on every pull request: a quality gate that fails the build on new bugs, vulnerabilities or untested code
- A security pass over a codebase: injection, secrets, weak crypto and other security hotspots to review
- Tracking technical debt and coverage across a team's projects over time
- A self-hosted alternative to SonarQube Cloud for private repositories

## Dependencies for SonarQube Hosting

- Postgres (included)
- A scanner where your code is built: the SonarScanner CLI, the GitHub Action, or the Maven, Gradle or .NET scanner

### Deployment Dependencies

- [SonarQube on GitHub](https://github.com/SonarSource/sonarqube)
- [SonarQube Community Build documentation](https://docs.sonarsource.com/sonarqube-community-build/)
- [Template source on GitHub](https://github.com/two-workspaces/sonarqube)

### Implementation Details

**Sign in.** The first boot takes two to four minutes: SonarQube creates its database and search indexes, the admin password is set, and it restarts on the public domain (a "starting for the first time" page shows meanwhile). Then open the SonarQube service's domain and sign in as `admin` with `SONAR_ADMIN_PASSWORD` from its **Variables** tab. The variable is used only while the admin account still has the default password: change the password later under **My Account**, **Security**.

**Analyse a project.** Under **My Account**, **Security**, generate a token (type *Global Analysis Token*), then create the project from the **Projects** page or let the first analysis create it. From the repository's root, with Docker:

```
docker run --rm -v "$PWD:/usr/src" \
  -e SONAR_HOST_URL=https://your-sonarqube.up.railway.app \
  -e SONAR_TOKEN=your-token \
  sonarsource/sonar-scanner-cli -Dsonar.projectKey=my-project
```

In GitHub Actions, add `SONAR_HOST_URL` and `SONAR_TOKEN` as repository secrets and use the official action:

```
- uses: actions/checkout@v7
  with: { fetch-depth: 0 }
- uses: SonarSource/sonarqube-scan-action@v8
  env:
    SONAR_TOKEN: ${{ secrets.SONAR_TOKEN }}
    SONAR_HOST_URL: ${{ secrets.SONAR_HOST_URL }}
```

Maven, Gradle and .NET projects use their own scanners (`mvn sonar:sonar`, the `org.sonarqube` Gradle plugin, `dotnet sonarscanner`) with the same URL and token. The results appear on the project's page a few seconds after the scanner finishes.

**Community Build limits.** This is SonarQube's free edition: it analyses the main branch of each project (no branch analysis or pull request decoration, which are paid features) and has no limit on lines of code or users.

**Users.** There's no public sign-up: the admin adds accounts under **Administration**, **Security**, **Users**, or connects GitHub, GitLab or SAML sign-in under **Administration**, **Authentication**.

**Custom domain.** Add it to the SonarQube service, set `SONAR_CORE_SERVERBASEURL` to `https://your-domain` and redeploy. It is used in links, badges and emails.

**Memory.** SonarQube runs four Java processes. Measured on Railway with the service capped at 2 GB and 2 vCPU: about 0.9 GB at rest, and about 1.1 GB while processing an analysis of Django (120,000 lines of Python, 12 seconds on the server). Postgres shows about 0.3 to 0.45 GB on the graph, most of it cache. SonarQube leaves about 1 GB of file cache behind when it starts, which Railway's memory graph counts; the template drops it a few minutes after each start, so the graph shows what the processes use. The service needs 2 GB, so it doesn't run on Railway's Free or Trial plans; below 2 GB it shows what to change instead of being killed in a loop. For very large projects, raise the compute engine's heap with a service variable such as `SONAR_CE_JAVAOPTS=-Xmx1g -Xms64m -XX:+UseSerialGC` (and the service's memory with it).

**Telemetry.** SonarQube shares anonymous usage statistics with SonarSource by default; set `SONAR_TELEMETRY_ENABLE=false` on the SonarQube service to turn it off.

**Email.** Notifications go out over SMTP (**Administration**, **Configuration**, **Email**); Railway opens outbound SMTP on the Pro plan only.

**Plugins.** Plugins installed from **Administration**, **Marketplace** are kept on the volume. A plugin that doesn't fit a new SonarQube version stops it from starting; the notice page then says where to remove it.

**Upgrades.** The template pins a SonarQube release. Each new release is tested and pushed to the template's repository, and Railway offers it to your deploys as an update; the database migration runs by itself on the next boot.

## Why Deploy SonarQube on Railway?

Railway is a singular platform to deploy your infrastructure stack. Railway will host your infrastructure so you don't have to deal with configuration, while allowing you to vertically and horizontally scale it.

By deploying SonarQube on Railway, you are one step closer to supporting a complete full-stack application with minimal burden. Host your servers, databases, AI agents, and more on Railway.

---

SonarQube and SonarSource are trademarks of SonarSource SA; this is an independent community template, not a SonarSource product, and it is not endorsed by SonarSource. SonarQube Community Build is licensed under LGPL-3.0 (its bundled analyzers under the Sonar Source-Available License); the template's own files are MIT.
