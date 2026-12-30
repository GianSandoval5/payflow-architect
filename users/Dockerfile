FROM maven:3.9-eclipse-temurin-21 AS builder
WORKDIR /source
COPY users/pom.xml .
COPY users/src src
RUN --mount=type=cache,id=payflow-users,target=/root/.m2 mvn -B -ntp package

FROM eclipse-temurin:21-jre
WORKDIR /app
COPY --from=builder /source/target/users-1.0.0.jar app.jar
USER 10001
ENTRYPOINT ["java","-jar","app.jar"]
