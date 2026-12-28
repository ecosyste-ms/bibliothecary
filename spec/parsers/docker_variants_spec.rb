# frozen_string_literal: true

require "spec_helper"

describe "docker discovery and parsing" do
  it "discovers Compose files and Dockerfile variants by basename" do
    paths = %w[ops/compose.yml ops/compose.yaml docker-compose.yaml images/Dockerfile.ci]
    expect(Bibliothecary.identify_manifests(paths + %w[mycompose.yaml docs/Dockerfile.ci/readme])).to eq(paths.sort)
    paths.first(3).each do |path|
      result = Bibliothecary.analyse_file(path, load_fixture("docker-compose.yml")).first
      expect(result[:dependencies].map(&:name)).to eq(%w[postgres redis])
      expect(result[:dependencies].first.source).to eq(path)
    end
    image = Bibliothecary.analyse_file(paths.last, load_fixture("Dockerfile")).first
    expect(image[:dependencies].first.name).to eq("ruby")
  end

  it "associates Compose and Dockerfile variants in the same directory" do
    entries = [["ops/compose.yaml", -> { "services: {}" }], ["ops/Dockerfile.dev", -> { "FROM ruby" }]]
    expect(Bibliothecary.analyse_entries(entries).map { |m| m[:related_paths] }).to eq([
      ["ops/compose.yaml"], ["ops/Dockerfile.dev"],
    ])
  end
end
