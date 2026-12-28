# frozen_string_literal: true

require "spec_helper"

describe "asdf discovery and parsing" do
  it "parses tool versions and ignores comments and blank lines" do
    result = Bibliothecary.analyse_file(".tool-versions", load_fixture("git-pkgs/asdf/.tool-versions")).first
    expect(result[:dependencies].map(&:name)).to eq(%w[nodejs ruby python golang erlang rust])
    expect(result[:dependencies].first.requirement).to eq("18.12.0")
  end

  it "retains fallback versions in order and identifies path installs" do
    contents = "ruby 3.3.1 system # fallback\r\nnodejs\r\npython path:./local"
    deps = Bibliothecary.analyse_file("app/.tool-versions", contents).first[:dependencies]
    expect(deps.map(&:requirement)).to eq(%w[3.3.1 system path:./local])
    expect(deps.last.local).to be(true)
    expect(deps.last.source).to eq("app/.tool-versions")
  end
end
