# frozen_string_literal: true

require "spec_helper"

describe "pnpm lockfile decoding" do
  def analyse(contents)
    Bibliothecary.analyse_file("pnpm-lock.yaml", contents).first
  end

  it "keeps package edges when snapshots are absent and reads mixed resolution fields" do
    result = analyse(<<~YAML)
      lockfileVersion: '9.0'
      importers:
        .:
          devDependencies:
            tool: {version: 1.0.0}
      packages:
        tool@1.0.0:
          engines: {node: '>=18'}
          os: [darwin, linux]
          dependencies:
            child: 2.0.0
        child@2.0.0:
          resolution: {tarball: 'file:child.tgz', integrity: 'sha512-abc'}
    YAML
    expect(result[:dependencies].map { |dep| [dep.name, dep.type, dep.integrity] }).to eq([
      ["tool", "development", nil], ["child", "development", "sha512-abc"],
    ])
  end

  it "respects explicit scalar tags and the first YAML document" do
    result = analyse(<<~YAML)
      lockfileVersion: '9.0'
      packages:
        hosted:
          name: !!str true
          version: '1.0'
      ---
      packages: {}
    YAML
    expect(result[:dependencies].map(&:name)).to eq(["true"])
  end

  it "still rejects aliases and malformed YAML even in unused metadata" do
    ["engines: &node [abc]\n    os: *node", "engines: [broken"].each do |metadata|
      result = analyse("lockfileVersion: '9.0'\npackages:\n  tool@1.0.0:\n    #{metadata}\n")
      expect(result[:success]).to be(false)
    end
  end
end
