FROM maven:3.9-eclipse-temurin-21 AS builder
WORKDIR /source
COPY ledger/pom.xml .
COPY ledger/src src
RUN --mount=type=cache,id=payflow-ledger,target=/root/.m2 mvn -B -ntp package

FROM eclipse-temurin:21-jre
WORKDIR /app
COPY --from=builder /source/target/quarkus-app/ ./
USER 10001
ENTRYPOINT ["java","-jar","quarkus-run.jar"]
