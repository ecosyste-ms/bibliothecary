# frozen_string_literal: true

require "spec_helper"

describe "nuget discovery and parsing" do
  it "reads F# and Visual Basic project references like C# references" do
    paths = %w[src/app.fsproj lib/app.vbproj]
    expect(Bibliothecary.identify_manifests(paths)).to match_array(paths)
    paths.each do |path|
      deps = Bibliothecary.analyse_file(path, File.read(fixture_path("example.csproj"))).first[:dependencies]
      expect(deps.first).to have_attributes(name: "Microsoft.AspNetCore", requirement: "1.1.1", source: path)
    end
  end

  it "distinguishes central versions and global build tools" do
    deps = Bibliothecary.analyse(fixture_path("git-pkgs/nuget")).first[:dependencies]
    expect(deps.map { |d| [d.name, d.requirement, d.type] }).to eq([
      ["Newtonsoft.Json", "13.0.3", "runtime"], ["Nerdbank.GitVersioning", "3.5.119", "development"]
    ])
  end

  it "reads nested versions on updates and skips removals" do
    xml = <<~XML
      <?xml version="1.0"?>
      <Project><ItemGroup>
        <PackageVersion Update="Json"><Version>2.0</Version></PackageVersion>
        <PackageVersion Remove="Other" />
      </ItemGroup></Project>
    XML
    deps = Bibliothecary.analyse_file("Directory.Packages.props", xml).first[:dependencies]
    expect(deps.map { |d| [d.name, d.requirement] }).to eq([["Json", "2.0"]])
  end
end
