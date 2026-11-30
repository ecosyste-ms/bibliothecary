# frozen_string_literal: true

require "spec_helper"

describe Bibliothecary::Parsers::Rpm do
  it "has a platform name" do
    expect(described_class.platform_name).to eq("rpm")
  end

  it "parses dependencies from .spec file" do
    result = described_class.analyse_contents("hello.spec", load_fixture("hello.spec"))

    expect(result).to eq({
      platform: "rpm",
      path: "hello.spec",
      dependencies: [
        Bibliothecary::Dependency.new(platform: "rpm", name: "gcc", requirement: "*", type: "build", source: "hello.spec"),
        Bibliothecary::Dependency.new(platform: "rpm", name: "make", requirement: "*", type: "build", source: "hello.spec"),
        Bibliothecary::Dependency.new(platform: "rpm", name: "gettext", requirement: ">= 0.19", type: "build", source: "hello.spec"),
        Bibliothecary::Dependency.new(platform: "rpm", name: "autoconf", requirement: "*", type: "build", source: "hello.spec"),
        Bibliothecary::Dependency.new(platform: "rpm", name: "automake", requirement: "*", type: "build", source: "hello.spec"),
        Bibliothecary::Dependency.new(platform: "rpm", name: "glibc", requirement: ">= 2.17", type: "runtime", source: "hello.spec"),
        Bibliothecary::Dependency.new(platform: "rpm", name: "info", requirement: "*", type: "runtime", source: "hello.spec"),
        Bibliothecary::Dependency.new(platform: "rpm", name: "info", requirement: "*", type: "runtime", source: "hello.spec"),
        Bibliothecary::Dependency.new(platform: "rpm", name: "info", requirement: "*", type: "runtime", source: "hello.spec"),
      ],
      kind: "manifest",
      project_name: nil,
      success: true,
    })
  end

  it "parses whitespace-separated dependencies with version constraints" do
    spec = <<~SPEC
      Name: demo
      Version: 1.0
      Requires: openssl >= 3.0.0 zlib >= 1.2.11
      BuildRequires: gcc make
    SPEC

    dependencies = described_class.parse_spec(spec).dependencies

    expect(dependencies.map { |dependency| [dependency.name, dependency.requirement, dependency.type] }).to eq([
      ["gcc", "*", "build"],
      ["make", "*", "build"],
      ["openssl", ">= 3.0.0", "runtime"],
      ["zlib", ">= 1.2.11", "runtime"],
    ])
  end

  it "skips macros, file paths, and rich dependencies" do
    expect(described_class.parse_dependency_line("%{name}")).to eq([])
    expect(described_class.parse_dependency_line("%(echo foo bar)")).to eq([])
    expect(described_class.parse_dependency_line("/bin/sh")).to eq([])
    expect(described_class.parse_dependency_line("(foo or bar)")).to eq([])
    expect(described_class.parse_dependency_line("(pkgA >= 1.0 with pkgA < 2.0)")).to eq([])
  end

  it "parses an operator without a following space" do
    expect(described_class.parse_dependency_line("foo >=1.0")).to eq([
      { name: "foo", requirement: ">= 1.0" },
    ])
  end

  it "does not emit suffixes attached to macro expansions" do
    expect(described_class.parse_dependency_line("%{python3}-devel")).to eq([])
  end

  it "preserves parentheses inside capability names" do
    expect(described_class.parse_dependency_line("libbar-devel(x86-64) >= 2.2")).to eq([
      { name: "libbar-devel(x86-64)", requirement: ">= 2.2" },
    ])
  end

  it "keeps capabilities after a file path" do
    expect(described_class.parse_dependency_line("/bin/sh openssl >= 3.0.0")).to eq([
      { name: "openssl", requirement: ">= 3.0.0" },
    ])
  end

  it "preserves macros in version constraints" do
    expect(described_class.parse_dependency_line("foo-libs = %{version}-%{release}")).to eq([
      { name: "foo-libs", requirement: "= %{version}-%{release}" },
    ])
  end

  it "preserves embedded macros in dependency names" do
    expect(described_class.parse_dependency_line("glibc%{?_isa} >= 2.28")).to eq([
      { name: "glibc%{?_isa}", requirement: ">= 2.28" },
    ])
  end

  it "consumes constraints after skipped dependency names" do
    expect(described_class.parse_dependency_line("%{python3}-devel >= 3.8")).to eq([])
    expect(described_class.parse_dependency_line("%{python3}-devel >=3.8")).to eq([])
    expect(described_class.parse_dependency_line("/usr/bin/pkg-config >= 0.29")).to eq([])
    expect(described_class.parse_dependency_line("/usr/bin/pkg-config >=0.29")).to eq([])
  end

  it "skips balanced rich dependency groups" do
    expect(described_class.parse_dependency_line("foo (bar or baz)")).to eq([
      { name: "foo", requirement: nil },
    ])
    expect(described_class.parse_dependency_line("(foo or bar) baz")).to eq([
      { name: "baz", requirement: nil },
    ])
  end

  it "parses mixed comma and whitespace separators" do
    expect(described_class.parse_dependency_line("foo >= 1.0, bar baz >=2.0")).to eq([
      { name: "foo", requirement: ">= 1.0" },
      { name: "bar", requirement: nil },
      { name: "baz", requirement: ">= 2.0" },
    ])
  end

  it "matches valid manifest filepaths" do
    expect(described_class.match?("hello.spec")).to be_truthy
    expect(described_class.match?("SPECS/package.spec")).to be_truthy
    expect(described_class.match?("package.rpm")).to be_falsey
    expect(described_class.match?("Makefile")).to be_falsey
  end
end
