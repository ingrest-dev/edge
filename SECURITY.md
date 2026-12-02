# Security policy

This image is part of Ingrest. Report vulnerabilities privately and keep the details private until a fix is out.

## How to report

- **GitHub:** a [private vulnerability report](https://github.com/ingrest-dev/edge/security/advisories/new) in this
  repository.
- **Email:** security@ingrest.com, if GitHub does not work for you.

Do not open public issues about vulnerabilities. Write in English or Russian. Include the image version (`nginx -v`)
or digest, steps to reproduce and what the vulnerability allows.

## Scope

- In scope: our build of `ghcr.io/ingrest-dev/edge` (Dockerfile, build flags, patches, bundled configs), the release
  workflows and the signed manifest `stable.json`.
- Flaws in nginx itself, its modules, LuaJIT, libmodsecurity or Debian packages go to their projects. Tell us too if
  the image is affected: we pin or patch the fix.
- Scanner reports without proof that the vulnerability affects this image are out of scope.

## Supported versions

Only the newest image in `stable.json` gets fixes. Panels with automatic security updates install a release labelled
`security` at once.

## Timeline

We acknowledge a report within 3 business days, tell you our decision within 7 days and publish the details once a
fix is released, or 90 days after the report unless we agree otherwise.
