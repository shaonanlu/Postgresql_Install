# Spec Delta

## MODIFIED Requirements

### Requirement: Source Download and SHA256 Integrity Verification
The installer SHALL download the official PostgreSQL source tarball and `.sha256` file from `ftp.postgresql.org/pub/source/v<version>/` into `.part` staging files inside the cache directory, reuse a cached tarball when its SHA256 matches, verify SHA256 on the `.part` files before atomically promoting them to final cache paths, and abort while cleaning `.part` files on any mismatch or interruption.

#### Scenario: Valid cached tarball reused
- **GIVEN** the target version tarball and matching `.sha256` exist in the cache directory and pass verification
- **WHEN** the fetch stage runs
- **THEN** the installer SHALL reuse the cached archive without re-downloading

#### Scenario: Checksum mismatch aborts safely
- **GIVEN** a downloaded `.part` tarball fails `sha256sum` verification
- **WHEN** integrity verification runs
- **THEN** the installer SHALL exit non-zero without promoting `.part` files to the final cache paths, without extracting or compiling, and SHALL remove `.part` staging files on exit

#### Scenario: Verified download commits atomically to cache
- **GIVEN** no valid cached tarball exists for the target version
- **WHEN** the fetch stage downloads `.part` files and SHA256 verification succeeds
- **THEN** the installer SHALL move the `.part` files to the final tarball and `.sha256` paths with no `.part` files left behind
