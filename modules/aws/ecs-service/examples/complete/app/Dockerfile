# With no base image and no RUN, the build reaches no registry and works on a machine of any architecture.
FROM scratch

ARG VERSION
LABEL org.opencontainers.image.version=$VERSION

COPY server /server
USER 65534:65534
ENTRYPOINT ["/server"]
