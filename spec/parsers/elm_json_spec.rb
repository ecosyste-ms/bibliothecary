# frozen_string_literal: true

require "spec_helper"

describe "elm discovery and parsing" do
  it "keeps application dependency groups and test scopes" do
    manifest = {
      type: "application",
      dependencies: { direct: { "elm/core" => "1.0.5" }, indirect: { "elm/json" => "1.1.3" } },
      "test-dependencies" => { direct: { "elm-explorations/test" => "2.2.0" }, indirect: {} }
    }
    result = Bibliothecary.analyse_entries([["app/elm.json", -> { JSON.generate(manifest) }]]).first
    expect(result[:dependencies].map { |d| [d.name, d.type, d.direct] }).to eq([
      ["elm/core", "runtime", true], ["elm/json", "runtime", false], ["elm-explorations/test", "test", true]
    ])
  end

  it "reads package names and ranges" do
    result = Bibliothecary.analyse(fixture_path("elm-modern")).first
    expect(result[:project_name]).to eq("example/library")
    expect(result[:dependencies].first).to have_attributes(name: "elm/core", requirement: "1.0.0 <= v < 2.0.0", direct: true)
  end
end
