# Localhost TLS test fixtures

The certificate and matching key in this directory were generated exclusively
for the loopback HTTPS test in `test/lifecycle_test.dart`. Both are public test
fixtures, valid for the test's pinned `localhost` certificate. Include both
PEM files with that test so a fresh checkout can run it.
