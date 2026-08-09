# Security policy

`moonopenmetrics` parses untrusted metric text but does not execute it or open
network connections. Applications should still enforce suitable input-size and
sample-count limits.

Report parser denial-of-service inputs, validation bypasses, output injection,
or other vulnerabilities through a private GitHub security advisory. If private
advisories are unavailable, contact the maintainer through the repository
owner's profile. Do not publish secrets, private metric data, or exploit details
in a public issue.

Security fixes are supported for the latest released version.
