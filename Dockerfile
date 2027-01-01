FROM dockurr/samba:4.25.4@sha256:ae1d2dc67d3d294aca50a54cba56f9a3b0bd3417089b006432b2bcb934673d93
# Upstream builds on alpine:edge and rebuilds rarely: apk upgrade pulls the fixes since then,
# including newer samba versions once edge has them (release notes list every version change)
RUN apk upgrade --no-cache
