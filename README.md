# Bibliothecary

Dependency manifest parsing library for https://github.com/ecosyste-ms

This is a maintained fork of the original [Bibliothecary](https://github.com/librariesio/bibliothecary) gem, with support for additional manifest formats and bug fixes.

## Installation

Requires Ruby 3.4 or above.

Add this line to your application's Gemfile:

```ruby
gem "ecosystems-bibliothecary", git: "https://github.com/ecosyste-ms/bibliothecary.git", require: "bibliothecary"
```

And then execute:

```shell
bundle install
```

## Usage

Identify package manager manifests from a list of files:

```ruby
Bibliothecary.identify_manifests(['package.json', 'README.md', 'index.js']) #=> 'package.json'
```

Parse a manifest file for it's dependencies:

```ruby
Bibliothecary.analyse_file 'bower.json', File.open('bower.json').read
```

Search a directory for manifest files and parse the contents:

```ruby
Bibliothecary.analyse('./')
```

`analyse_entries` accepts an enumerable of pairs. Each pair contains a normalized, repository-relative file path and a callable that returns the file contents as a string.

```ruby
entries = paths.lazy.map { |path| [path, -> { repository.read(path) }] }
Bibliothecary.analyse_entries(entries)
```

Bibliothecary calls each reader at most once, before advancing to the next entry. It reads files that match a parser or need a content check, then associates manifests and lockfiles in directory order. The last entry for a repeated path takes precedence.

For archives, supply regular files with forward slashes and strip the archive root first. The caller handles links, archive metadata and size limits.

To skip dependency directories at any depth, set `ignored_dir_names` before scanning a directory or passing a list of files. Names match whole directory components and are case-sensitive.

```ruby
Bibliothecary.configure do |config|
  config.ignored_dir_names = %w[node_modules bower_components]
end
```

This skips `frontend/node_modules/pkg/package.json` and keeps `frontend/my_node_modules/package.json`. The list defaults to empty, so the existing [configuration](lib/bibliothecary/configuration.rb) for `ignored_dirs` still matches paths relative to the scan root.

## Dependency fields

Each parsed dependency is a `Bibliothecary::Dependency` with:

| Field | Type | Description |
|-------|------|-------------|
| `name` | String | Package name |
| `requirement` | String | Version requirement (defaults to `"*"`) |
| `platform` | String | Package manager platform (e.g. `"npm"`, `"maven"`) |
| `type` | String | Dependency scope: `"runtime"`, `"development"`, `"test"`, etc. |
| `direct` | Boolean | Direct dependency (vs transitive) |
| `deprecated` | Boolean | Deprecated dependency |
| `local` | Boolean | Local/file path dependency |
| `optional` | Boolean | Optional dependency |
| `original_name` | String | Original name before aliasing/normalization |
| `original_requirement` | String | Original requirement before resolution |
| `source` | String | Path to the manifest file |
| `integrity` | String | Lockfile integrity hash (see table below) |

## Integrity hash support

The `integrity` field is populated for lockfiles that include per-dependency hashes:

| Lockfile | Platform | Hash format |
|----------|----------|-------------|
| package-lock.json | npm | `sha512-...` |
| pnpm-lock.yaml | npm | `sha512-...` |
| yarn.lock (v2+) | npm | `sha512-...` |
| bun.lock | npm | `sha512-...` |
| deno.lock | deno | `sha512-...` |
| actions.lock | actions | `sha1-...` |
| go.sum | go | `h1:...` |
| Gemfile.lock | rubygems | `sha256=...` |
| poetry.lock | pypi | `sha256:...` |
| uv.lock | pypi | `sha256:...` |
| composer.lock | packagist | `sha1=...` |
| Cargo.lock | cargo | `sha256=...` |
| conda-lock.yml | conda | `sha256-...` or `md5-...` |
| Podfile.lock | cocoapods | `sha1=...` |
| mix.lock | hex | `sha256=...` |
| rebar.lock | hex | `sha256=...` |
| manifest.toml (Gleam) | hex | `sha256=...` |
| buf.lock | buf | `b5:...` or `shake256:...` |
| stack.yaml.lock | hackage | `sha256=...` |

## Supported package manager file formats

- Actions
  - action.yml
  - action.yaml
  - .github/workflows/\*.yml
  - .github/workflows/\*.yaml
  - .github/workflows/actions.lock
- Alpm
  - PKGBUILD
- Anaconda
  - environment.yml
  - environment.yaml
  - conda-lock.yml
- Apk
  - APKBUILD
- asdf
  - .tool-versions
- Bazel
  - MODULE.bazel
- BentoML
  - bentofile.yaml
- Bower
  - bower.json
- Buf
  - buf.yaml
  - buf.lock
- Cargo
  - Cargo.toml
  - Cargo.lock
- Carthage
  - Cartfile
  - Cartfile.private
  - Cartfile.resolved
- Clojars
  - project.clj
- CocoaPods
  - Podfile
  - \*.podspec
  - Podfile.lock
  - \*.podspec.json
- Cog
  - cog.yaml
- Conan
  - conanfile.py
  - conanfile.txt
  - conan.lock
- CPAN
  - META.json
  - META.yml
  - cpanfile
  - cpanfile.snapshot
  - Makefile.PL
  - Build.PL
- CRAN
  - DESCRIPTION
  - renv.lock
- Deb
  - debian/control
  - control
- Deno
  - deno.json
  - deno.jsonc
  - deno.lock
- Docker
  - docker-compose\*.yml
  - docker-compose.yaml
  - compose.yml
  - compose.yaml
  - Dockerfile.\*
  - Dockerfile
- Dub
  - dub.json
  - dub.sdl
- DVC
  - dvc.yaml
- Elm
  - elm.json
  - elm-package.json
  - elm_dependencies.json
  - elm-stuff/exact-dependencies.json
- Git
  - .gitmodules
- Go
  - go.mod
  - go.sum
  - glide.yaml
  - glide.lock
  - Godeps/Godeps.json
  - Godeps
  - vendor/manifest
  - vendor/vendor.json
  - Gopkg.toml
  - Gopkg.lock
  - go-resolved-dependencies.json
- Hackage
  - \*.cabal
  - \*cabal.config
  - stack.yaml.lock
  - cabal.project.freeze
- Haxelib
  - haxelib.json
- Helm
  - Chart.yaml
  - Chart.lock
  - requirements.yaml
  - requirements.lock
- Hex
  - mix.exs
  - mix.lock
  - gleam.toml
  - manifest.toml
  - rebar.lock
- Homebrew
  - Brewfile
  - Brewfile.lock.json
- Julia
  - REQUIRE
  - Project.toml
  - Manifest.toml
- Lean
  - lakefile.toml
  - lakefile.lean
  - lake-manifest.json
- LuaRocks
  - \*.rockspec
- Maven
  - ivy.xml
  - pom.xml
  - build.gradle
  - build.gradle.kts
  - gradle-dependencies-q.txt
  - maven-resolved-dependencies.txt
  - sbt-update-full.txt
  - maven-dependency-tree.txt
  - maven-dependency-tree.dot
  - gradle.lockfile
  - verification-metadata.xml
- Meteor
  - versions.json
- MLflow
  - MLmodel
- Nimble
  - \*.nimble
- Nix
  - flake.nix
  - flake.lock
  - nix/sources.json
  - npins/sources.json
- npm
  - package.json
  - package-lock.json
  - npm-shrinkwrap.json
  - yarn.lock
  - pnpm-lock.yaml
  - pnpm-workspace.yaml
  - bun.lock
  - npm-ls.json
- Nuget
  - Project.json
  - Project.lock.json
  - packages.lock.json
  - packages.config
  - \*.nuspec
  - \*.csproj
  - \*.vbproj
  - \*.fsproj
  - Directory.Packages.props
  - paket.lock
  - project.assets.json
  - \*.deps.json
- Ollama
  - Modelfile
- Packagist
  - composer.json
  - composer.lock
- pre-commit
  - .pre-commit-config.yaml
  - prek.toml
- Pub
  - pubspec.yaml
  - pubspec.lock
- PyPi
  - setup.py
  - requirements\*.txt
  - requirements\*.pip
  - requirements\*.in
  - requirements.frozen
  - Pipfile
  - Pipfile.lock
  - pyproject.toml
  - poetry.lock
  - uv.lock
  - pylock.toml
  - pdm.lock
  - pip-resolved-dependencies.txt
  - pip-dependency-graph.json
- Rpm
  - \*.spec
- RubyGems
  - Gemfile
  - Gemfile.lock
  - gems.rb
  - gems.locked
  - \*.gemspec
- Shards
  - shard.yml
  - shard.lock
- Swift
  - Package.swift
  - Package.resolved
- Vcpkg
  - vcpkg.json
  - _generated-vcpkg-list.json

## Development

After checking out the repo, run `bin/setup` to install dependencies. Then, run `bundle exec rspec` to run the tests. You can also run `bin/console` for an interactive prompt that will allow you to experiment.

To install this gem onto your local machine, run `bundle exec rake install`.

To regenerate the supported file formats list in this README, run `bundle exec rake readme:update`.

To release a new version:
* in `CHANGELOG.md`, move the changes under `"Unreleased"` into a new section with your version number
* bump and commit the version number in `version.rb` in the `main` branch
* and then run `bundle exec rake release`, which will create a git tag for the version, push git commits and tags, and push the `.gem` file to [rubygems.org](https://rubygems.org).

## Contributing

Bug reports and pull requests are welcome on GitHub at https://github.com/ecosyste-ms/bibliothecary. This project is intended to be a safe, welcoming space for collaboration, and contributors are expected to adhere to the [Contributor Covenant](http://contributor-covenant.org) code of conduct.
