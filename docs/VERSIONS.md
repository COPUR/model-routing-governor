# Version Rule and Pinned Versions

**Stage:** `v_sketch`

## Version rule

> **Version: latest stable, pinned, auto-bumped.**

- Every language, framework, library, plugin and CI action uses the **latest stable** release. Milestone, RC, beta and alpha releases are never used.
- Every version is **pinned exactly** in the build files (`pom.xml`, `governor-bom/pom.xml`, `.mvn/wrapper/maven-wrapper.properties`, workflow files). Floating versions (`latest`, version ranges, `RELEASE`) are not reproducible and are rejected in review.
- Versions are **auto-bumped** by Dependabot (`.github/dependabot.yml`), which opens pull requests for new stable releases of Maven dependencies, the Maven wrapper and GitHub Actions. A bump is merged only when CI is green; a failing bump becomes debt on the next work item, consistent with the non-blocking gate rule.
- The Java toolchain tracks the **latest LTS** release of Java (currently Java 25).

## Pinned versions (verified 30 Dec 2026)

| Component | Pinned version | Source checked | Notes |
| :--- | :--- | :--- | :--- |
| Java | **25** (LTS) | Adoptium available releases: latest LTS = 25 | `maven.compiler.release=25` |
| Spring Boot | **4.2.1** | Maven Central `org.springframework.boot:spring-boot-dependencies` release 4.2.1 | Latest 4.x line; Spring AI 2.1.1 is built on Boot 4.2.1 |
| Spring Framework | 7.1.1 | Managed by Spring Boot 4.2.1 | |
| Spring AI | **2.1.1** | Maven Central `org.springframework.ai:spring-ai-bom` release 2.1.1; Spring blog 18 Dec 2026 | BOM import |
| Spring Cloud | not used | Maven Central `spring-cloud-dependencies` release 2026.0.1 (built on Boot 4.2.1) | No Spring Cloud component is needed; if one is added later, pin 2026.0.1 or its latest stable successor |
| Flyway | **13.15.0** (`flyway-core` + `flyway-database-postgresql`) | Maven Central release 13.15.0 | Newer than the 12.11.0 managed by Boot 4.2.1; overridden explicitly in the BOM |
| Micrometer | **1.18.1** | Maven Central release 1.18.1; same as Boot 4.2.1 managed | |
| Micrometer Tracing | **1.8.1** | Maven Central `micrometer-tracing-bom` release 1.8.1 | Bridges to OpenTelemetry |
| OpenTelemetry | **1.69.1** | Maven Central `opentelemetry-bom` release 1.69.1 | Newer than the 1.68.0 managed by Boot 4.2.1; overridden explicitly |
| Temporal Java SDK | **1.42.0** | Maven Central `io.temporal:temporal-sdk` release 1.42.0 | Optional adapter only |
| ONNX Runtime | **1.32.0** | Maven Central `com.microsoft.onnxruntime:onnxruntime` release 1.32.0 | Optional local support-score model |
| PostgreSQL JDBC | **42.7.15** | Maven Central release 42.7.15; same as Boot managed | |
| JUnit Jupiter | **6.1.3** | Maven Central latest stable 6.1.3 (6.2.0-M1 is a milestone) | |
| Cucumber JVM | **8.1.0** | Maven Central release 8.1.0 | Gherkin acceptance tests |
| Testcontainers | **2.0.5** | Maven Central `testcontainers-bom` release 2.0.5 | Postgres integration tests |
| springdoc-openapi | **3.3.1** | Maven Central release 3.3.1 | OpenAPI for the REST service |
| Maven | **3.10.3** (wrapper) | Maven Central latest stable 3.x (4.0.0-rc-7 is a release candidate) | |
| Maven Compiler Plugin | **3.16.0** | Maven Central latest stable 3.16.0 | |

## Build files in this sketch

- `pom.xml` — parent aggregator, Java 25, pinned plugin versions.
- `governor-bom/pom.xml` — pinned dependency versions and BOM imports.
- `.github/dependabot.yml` — automated update policy.
- `.github/workflows/ci.yml` — validates the pinned build on Java 25.

The module POMs are created during `v0.1`; they inherit from this parent and take versions only from `governor-bom`.
