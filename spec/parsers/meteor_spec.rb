# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

describe Bibliothecary::Parsers::Meteor do
  it "has a platform name" do
    expect(described_class.platform_name).to eq("meteor")
  end

  it "parses dependencies from versions.json" do
    expect(described_class.analyse_contents("versions.json", load_fixture("versions.json"))).to eq({
                                                                                                     platform: "meteor",
                                                                                                     path: "versions.json",
                                                                                                     project_name: nil,
                                                                                                     dependencies: [
        Bibliothecary::Dependency.new(platform: "meteor", name: "accounts-base", requirement: "1.1.2", type: "runtime", source: "versions.json"),
        Bibliothecary::Dependency.new(platform: "meteor", name: "application-configuration", requirement: "1.0.3", type: "runtime", source: "versions.json"),
        Bibliothecary::Dependency.new(platform: "meteor", name: "base64", requirement: "1.0.1", type: "runtime", source: "versions.json"),
        Bibliothecary::Dependency.new(platform: "meteor", name: "binary-heap", requirement: "1.0.1", type: "runtime", source: "versions.json"),
        Bibliothecary::Dependency.new(platform: "meteor", name: "tracker", requirement: "1.0.3", type: "runtime", source: "versions.json"),
        Bibliothecary::Dependency.new(platform: "meteor", name: "underscore", requirement: "1.0.1", type: "runtime", source: "versions.json"),
      ],
                                                                                                     kind: "manifest",
                                                                                                     success: true,
                                                                                                   })
  end

  it "ignores documentation version lists in archives and individual files" do
    path = "website/versions.json"
    versions = %q(  ["3.6", "2.5", "1.12", "0.6"])

    expect(Bibliothecary.analyse_entries([[path, -> { versions }]])).to be_empty
    expect(Bibliothecary.analyse_file(path, versions)).to be_empty
  end

  it "reports invalid JSON even when it starts with an array" do
    result = Bibliothecary.analyse_file("versions.json", '["3.6",')
    expect(result).to contain_exactly(include(platform: "meteor", success: false))
  end

  it "recognizes nested Meteor manifests with and without contents" do
    path = "packages/example/versions.json"
    expect(Bibliothecary.identify_manifests([path])).to eq([path])
    results = Bibliothecary.analyse_entries([[path, -> { load_fixture("versions.json") }]])
    expect(results).to contain_exactly(include(platform: "meteor", success: true, dependencies: have_attributes(size: 6)))
  end

  it "keeps read failures local to the affected manifest during directory scans" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "versions.json")
      File.write(path, "{}")
      File.write(File.join(dir, "package.json"), "{}")
      allow(File).to receive(:read).and_call_original
      [Errno::EACCES, Encoding::InvalidByteSequenceError].each do |error|
        allow(File).to receive(:read).with(path).and_raise(error)
        expect(Bibliothecary.analyse(dir)).to contain_exactly(
          include(path: "versions.json", success: false),
          include(path: "package.json", success: true)
        )
      end
    end
  end

  it "continues content discovery across invalid and incompatible encodings" do
    files = [
      { file_path: "bad/versions.json", contents: "\xFF" },
      { file_path: "wide/versions.json", contents: "[]".encode("UTF-16LE") },
      { file_path: "docs/versions.json", contents: '["1.0"]' },
      { file_path: "app/versions.json", contents: load_fixture("versions.json") },
    ]

    expect(Bibliothecary.find_manifests_from_contents(files).flat_map(&:manifests)).to contain_exactly(
      "bad/versions.json", "wide/versions.json", "app/versions.json"
    )
  end

  it "matches valid manifest filepaths" do
    expect(described_class.match?("versions.json")).to be_truthy
  end
end
