import Dependencies._

ThisBuild / scalaVersion := "2.13.12"

val circeVersion = "0.14.6"

lazy val root = (project in file("."))
  .settings(
    name := "example",
    libraryDependencies ++= Seq(
      "org.typelevel" %% "cats-core" % "2.9.0",
      "org.slf4j" % "slf4j-api" % "1.7.36",
      "io.circe" %% "circe-core" % circeVersion,
      "org.scala-js" %%% "scalajs-dom" % "2.8.0",
      "org.scalameta" %% "munit" % "0.7.29" % Test,
      "javax.servlet" % "javax.servlet-api" % "4.0.1" % "provided",
      "org.http4s" %% "http4s-core" % Versions.http4s
    ),
    // "com.example" % "commented-out" % "1.0.0",
    /* "com.example" % "block-commented" % "1.0.0" */
    excludeDependencies += "commons-logging" % "commons-logging"
  )
