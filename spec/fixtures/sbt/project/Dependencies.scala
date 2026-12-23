import sbt._

object Dependencies {
  object Versions {
    val http4s = "0.23.25"
    val logback = "1.4.14"
  }

  val http4sDsl = "org.http4s" %% "http4s-dsl" % Versions.http4s
  val logback = "ch.qos.logback" % "logback-classic" % Versions.logback % Runtime
}
