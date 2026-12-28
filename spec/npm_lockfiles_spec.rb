# frozen_string_literal: true

require "spec_helper"

describe "npm lockfile compatibility" do
  it "keeps workspace links and aliases in compact and formatted package locks" do
    contents = load_fixture("git-pkgs/npm-alias/package-lock.json")
    formatted = Bibliothecary.analyse_file("package-lock.json", contents)
    compact = JSON.generate(JSON.parse(contents))
    expect(Bibliothecary.analyse_file("package-lock.json", compact)).to eq(formatted)

    deps = formatted.first.fetch(:dependencies)
    expect(deps.select(&:local).map(&:name)).to eq(["foo"])
    expect(deps.filter_map { |d| [d.original_name, d.name, d.type] if d.original_name }).to eq([
      ["my-lodash", "lodash", "runtime"],
      ["inner-alias", "left-pad", "runtime"],
      ["scoped-alias", "@types/node", "development"],
    ])
  end

  it "separates integrity from tarball URLs and skips local pnpm sources" do
    contents = load_fixture("git-pkgs/pnpm-sources/pnpm-lock.yaml")
    parsed = Bibliothecary.analyse_file("pnpm-lock.yaml", contents)
    expect(Bibliothecary.analyse_file("pnpm-lock.yaml", contents.gsub("\n", "\r\n"))).to eq(parsed)

    deps = parsed.first.fetch(:dependencies)
    expect(deps.map(&:name)).to eq(%w[a b c d e f g h])
    expect(deps.filter_map { |d| [d.name, d.integrity] if d.integrity }).to eq([
      ["c", "sha512-abc"], ["e", "sha512-eee"],
    ])
    expect(deps.find { |d| d.name == "d" }.requirement).to eq("0.1.0")
  end
end
