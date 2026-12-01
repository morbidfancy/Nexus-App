# Build from the repository root so the shared package is in the context:
#   docker build -f agent/Dockerfile -t nexus-pulse-agent .
FROM dart:3.14 AS build
WORKDIR /src
COPY packages/pulse_metrics packages/pulse_metrics
COPY agent/pubspec.yaml agent/pubspec.lock agent/
RUN cd agent && dart pub get --enforce-lockfile
COPY agent agent
RUN mkdir -p /out && cd agent && dart compile exe bin/nexus_pulse_agent.dart -o /out/nexus-pulse-agent

# Debian slim provides coreutils `df`, used read-only for mount usage.
FROM debian:bookworm-slim
COPY --from=build /out/nexus-pulse-agent /usr/local/bin/nexus-pulse-agent
USER 65534:65534
EXPOSE 9465
ENTRYPOINT ["/usr/local/bin/nexus-pulse-agent"]
