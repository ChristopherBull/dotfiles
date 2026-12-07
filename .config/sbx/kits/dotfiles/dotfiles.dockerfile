# syntax=docker/dockerfile:1
# The overlay the dotfiles kit lays over the sandbox: one profile script.
# Staged rather than copied straight into scratch: COPY --chmod gives the
# parents it creates the file's mode too, and the overlay's /etc replaces the
# sandbox's, so a 0644 /etc locked every non-root process (git, dpkg, apt's
# _apt resolver) out of it.
FROM debian:trixie-slim AS build
COPY zz-login-shell.sh /tmp/
RUN install -D -m 0644 /tmp/zz-login-shell.sh /out/etc/profile.d/zz-login-shell.sh \
 && chmod 0755 /out/etc /out/etc/profile.d \
 && chown -R 0:0 /out
FROM scratch
COPY --from=build /out /
