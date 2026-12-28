# frozen_string_literal: true

require "spec_helper"

describe "actions-lock discovery and parsing" do
  let(:path) { ".github/workflows/actions.lock" }

  it "associates workflows and keeps direct pins distinct from transitive pins" do
    entries = [
      [path, -> { File.read(fixture_path("git-pkgs/github-actions/actions.lock")) }],
      [".github/workflows/test.yml", -> { "jobs: {test: {steps: [{uses: actions/checkout@v5.0.1}]}}" }]
    ]
    lock = Bibliothecary.analyse_entries(entries).find { |m| m[:kind] == "lockfile" }
    expect(lock[:related_paths]).to eq([".github/workflows/test.yml"])
    expect(lock[:dependencies].find { |d| d.name == "actions/attest" }).to have_attributes(
      requirement: "v1.4.1", direct: false, integrity: /\Asha1-67422/
    )
    checkout = lock[:dependencies].select { |d| d.name == "actions/checkout" && d.direct }
    expect(checkout.map(&:requirement)).to match_array(%w[v5.0.1 v6.0.2])
  end

  it "reads legacy tags, branches and keys containing a commit" do
    contents = File.read(fixture_path("git-pkgs/github-actions/actions-v0.0.1.lock"))
    deps = Bibliothecary.analyse_file(path, contents).first[:dependencies]
    expect(deps.map(&:requirement)).to eq(%w[v4 main v2])
    expect(deps.map(&:direct)).to eq([true, true, false])
  end

  it "only discovers locks under the workflows directory" do
    expect(Bibliothecary.identify_manifests([path, "actions.lock", "other/actions.lock"])).to eq([path])
    expect(Bibliothecary.analyse_file("actions.lock", "dependencies: {}")).to be_empty
  end
end
