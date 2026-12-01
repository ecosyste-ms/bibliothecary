import mill._, scalalib._

object foo extends ScalaModule {
  def scalaVersion = "2.13.8"
  def ivyDeps = Agg(
    ivy"org.typelevel::cats-core:2.9.0",
    ivy"com.google.guava:guava:33.0.0-jre"
  )
}
