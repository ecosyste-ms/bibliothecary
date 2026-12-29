require 'spec_helper'

describe Bibliothecary::Parsers::Actions do
  it 'has a platform name' do
    expect(described_class.platform_name).to eq('actions')
  end

  it 'parses dependencies from node actions.yml' do
    expect(described_class.analyse_contents('action.yml', load_fixture('action.yml'))).to eq({
      platform: "actions",
      path: "action.yml",
      dependencies: [
        Bibliothecary::Dependency.new(platform: "actions", name: "dist/index.js", requirement: "node16", type: "javascript", source: "action.yml")
      ],
      kind: 'manifest',
      project_name: nil,
      success: true
    })
  end

  it 'parses dependencies from docker actions.yml' do
    expect(described_class.analyse_contents('action.yml', load_fixture('docker-action.yml'))).to eq({
      platform: "actions",
      path: "action.yml",
      dependencies: [
        Bibliothecary::Dependency.new(platform: "actions", name: "Dockerfile", requirement: "*", type: "docker", source: "action.yml")
      ],
      kind: 'manifest',
      project_name: nil,
      success: true
    })
  end

  it 'parses dependencies from composite actions.yml' do
    expect(described_class.analyse_contents('action.yml', load_fixture('composite-action.yml'))).to eq({
      platform: "actions",
      path: "action.yml",
      dependencies: [
        Bibliothecary::Dependency.new(platform: "actions", name: "aws-actions/configure-aws-credentials", requirement: "v1", type: "composite", source: "action.yml"),
        Bibliothecary::Dependency.new(platform: "actions", name: "actions/setup-node", requirement: "v2", type: "composite", source: "action.yml")
      ],
      kind: 'manifest',
      project_name: nil,
      success: true
    })
  end

  it 'parses dependencies from workflow.yml' do
    expect(described_class.analyse_contents('.github/workflows/ci.yml', load_fixture('workflow.yml'))).to eq({
      platform: "actions",
      path: ".github/workflows/ci.yml",
      dependencies: [
        Bibliothecary::Dependency.new(platform: "actions", name: "actions/bin/shellcheck", requirement: "master", type: "composite", source: ".github/workflows/ci.yml"),
        Bibliothecary::Dependency.new(platform: "actions", name: "docker://replicated/dockerfilelint", requirement: "*", type: "composite", source: ".github/workflows/ci.yml"),
        Bibliothecary::Dependency.new(platform: "actions", name: "actions/docker/cli", requirement: "master", type: "composite", source: ".github/workflows/ci.yml"),
        Bibliothecary::Dependency.new(platform: "actions", name: "docker://node", requirement: "6", type: "composite", source: ".github/workflows/ci.yml"),
        Bibliothecary::Dependency.new(platform: "actions", name: "redis", requirement: "5", type: "docker", source: ".github/workflows/ci.yml"),
        Bibliothecary::Dependency.new(platform: "actions", name: "postgres", requirement: "10", type: "docker", source: ".github/workflows/ci.yml")
      ],
      kind: 'manifest',
      project_name: nil,
      success: true
    })
  end

  it 'parses docker references with registry ports and digests' do
    action = <<~YAML
      name: Fixture
      runs:
        using: composite
        steps:
          - uses: docker://alpine:3.20
          - uses: docker://localhost:5000/img:1
          - uses: docker://localhost:5000/img
          - uses: docker://alpine@sha256:abc123
          - uses: docker://ghcr.io/o/img:2@sha256:def456
    YAML
    expect(described_class.parse_manifest(action).dependencies.map { |d| [d.name, d.requirement] }).to eq([
      ["docker://alpine", "3.20"],
      ["docker://localhost:5000/img", "1"],
      ["docker://localhost:5000/img", "*"],
      ["docker://alpine", "sha256:abc123"],
      ["docker://ghcr.io/o/img", "2"]
    ])

    docker_action = "name: Fixture\nruns:\n  using: docker\n  image: docker://localhost:5000/img@sha256:abc123\n"
    expect(described_class.parse_manifest(docker_action).dependencies.map { |d| [d.name, d.requirement] }).to eq([
      ["docker://localhost:5000/img", "sha256:abc123"]
    ])

    workflow = <<~YAML
      on: push
      jobs:
        test:
          runs-on: ubuntu-latest
          services:
            db:
              image: localhost:5000/postgres:16
            cache: redis@sha256:abc123
            optional:
              image: ''
            unset:
              ports: ['80']
            expression:
              image: ${{ matrix.redis && 'redis:7' || '' }}
    YAML
    expect(described_class.analyse_contents('.github/workflows/ci.yml', workflow)[:dependencies].map { |d| [d.name, d.requirement] }).to eq([
      ["localhost:5000/postgres", "16"],
      ["redis", "sha256:abc123"]
    ])
  end

  def workflow_result(contents, path = '.github/workflows/ci.yml')
    Bibliothecary.analyse_entries([[path, -> { contents }]]).fetch(0)
  end

  context 'when Psych supports parse_symbols', if: YAML.method(:safe_load).parameters.include?([:key, :parse_symbols]) do
    it 'reads colon-prefixed workflow values' do
      result = workflow_result(<<~YAML)
        on: push
        jobs:
          build:
            runs-on: ubuntu-latest
            env:
              LISTEN: :8080
            steps:
              - uses: actions/checkout@v4
      YAML
      expect(result[:dependencies].map(&:name)).to eq(['actions/checkout'])
    end

    it 'reads colon-prefixed values when resolving aliases' do
      result = workflow_result(<<~YAML)
        on: push
        env:
          LISTEN: &port :8080
        jobs:
          build:
            runs-on: ubuntu-latest
            env:
              HTTP_ADDR: *port
            steps:
              - uses: actions/checkout@v4
      YAML
      expect(result[:dependencies].map(&:name)).to eq(['actions/checkout'])
    end
  end

  it 'keeps steps and static services when another service map is dynamic' do
    result = workflow_result(<<~YAML)
      on: push
      jobs:
        test:
          runs-on: ubuntu-latest
          services: ${{ fromJSON(vars.SERVICES) }}
          steps:
            - uses: actions/checkout@v4
        build:
          runs-on: ubuntu-latest
          services:
            cache:
              image: redis:7
          steps:
            - run: echo build
    YAML
    expect(result[:dependencies].map { |d| [d.name, d.requirement] }).to contain_exactly(
      ['actions/checkout', 'v4'], ['redis', '7']
    )
  end

  it 'reads aliased steps and services alongside timestamp values' do
    result = workflow_result(<<~YAML)
      on: push
      env:
        START: 2025-04-01T00:00:00Z
        DAY: 2025-04-01
      jobs:
        build:
          runs-on: ubuntu-latest
          steps: &steps
            - uses: actions/checkout@v4
          services:
            db: &db
              image: postgres:16
        test:
          runs-on: ubuntu-latest
          steps: *steps
          services:
            db: *db
    YAML
    expect(result[:dependencies].map { |d| [d.name, d.requirement] }).to include(
      ['actions/checkout', 'v4'], ['postgres', '16']
    )
  end

  it 'counts aliases against the most recently declared nested anchor' do
    stub_const('Bibliothecary::Parsers::Actions::MAX_ALIAS_NODES', 40)
    result = workflow_result(<<~YAML)
      on: push
      jobs:
        test:
          runs-on: ubuntu-latest
          env: &config
            MODE: &config test
            FIRST: one
            SECOND: two
          steps:
            - uses: actions/checkout@v4
              with:
                ref: *config
                path: *config
    YAML
    expect(result[:dependencies].map(&:name)).to eq(['actions/checkout'])
  end

  it 'rejects recursive and excessively expanded aliases' do
    recursive = "env: &env [*env]\njobs: {}"
    repeated = "jobs: {}\na: &a [1,2,3,4,5,6,7,8,9,10]\n"
    %w[a b c d e f].each_cons(2) do |prev, name|
      repeated << "#{name}: &#{name} [#{(["*#{prev}"] * 10).join(', ')}]\n"
    end
    [recursive, repeated].each do |yaml|
      expect(workflow_result(yaml)).to include(success: false)
    end
  end

  it 'parses action.yml in the workflow directory as a workflow' do
    result = workflow_result(<<~YAML, '.github/workflows/action.yml')
      on: push
      jobs:
        test:
          runs-on: ubuntu-latest
          steps:
            - uses: actions/checkout@v4
    YAML
    expect(result[:dependencies].map(&:name)).to eq(['actions/checkout'])
  end

  it 'returns no dependencies for a commented out workflow' do
    expect(workflow_result("# on: push\n")).to include(success: true, dependencies: [])
  end

  it 'skips nested configuration and disabled workflows' do
    paths = %w[config/labels.yml ci.yml.disabled build.yaml.bak]
    entries = paths.map { |path| [".github/workflows/#{path}", -> { "jobs: {}" }] }
    expect(Bibliothecary.analyse_entries(entries)).to be_empty
  end

  it 'matches valid manifest filepaths' do
    expect(described_class.match?('action.yml')).to be_truthy
    expect(described_class.match?('action.yaml')).to be_truthy

    expect(described_class.match?('.github/workflows/ci.yml')).to be_truthy
    expect(described_class.match?('.github/workflows/build.yaml')).to be_truthy
  end

  it "doesn't match invalid manifest filepaths" do
    expect(described_class.match?('test/foo/aaction.yml')).to be_falsey
  end
end
