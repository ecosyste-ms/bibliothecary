# frozen_string_literal: true

require "spec_helper"

describe "buf discovery and parsing" do
  it "keeps registry ports separate from references and pairs locks by directory" do
    files = Bibliothecary.analyse(fixture_path("git-pkgs/buf")).to_h { |m| [m[:path], m] }
    expect(files["v1/buf.yaml"][:related_paths]).to eq(["v1/buf.lock"])
    expect(files["v1/buf.yaml"][:dependencies].last).to have_attributes(
      name: "proto.example.org:8443/ledger/money", requirement: "stable", direct: true
    )
    expect(files["v1/buf.lock"][:dependencies].first.integrity).to start_with("shake256:")
    expect(files["v2/buf.lock"][:dependencies].first).to have_attributes(
      name: "buf.build/atelier/money", requirement: "9247f4104d234e2fa5f28ed89a1ee738", integrity: /\Ab5:/
    )
    expect(files["v2/buf.yaml"][:dependencies].first.requirement).to eq("*")
  end

  it "skips malformed module paths and rejects unknown versions" do
    yaml = "version: v1\ndeps: [buf.build/bad, buf.build/../name, 'buf.build/a/b:']"
    expect(Bibliothecary.analyse_file("buf.yaml", yaml).first[:dependencies]).to be_empty
    expect(Bibliothecary.analyse_file("buf.yaml", "version: unknown").first[:success]).to be(false)
  end
end
