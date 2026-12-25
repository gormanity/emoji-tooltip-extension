# Offline test of the Fastfile, including the upload/review boundary.
require "tmpdir"
require "fileutils"
require "yaml"
require "json"
require "open3"

# Bash 3 on macOS does not reliably stop on a false [[ ]] under set -e.
root = File.expand_path("..", __dir__)
workflow = YAML.load_file(File.join(root, ".github/workflows/safari-app-store.yml"))
gate = workflow.dig("jobs", "publish", "steps").find { |step| step["name"] == "Check release target" }.fetch("run")
version = JSON.parse(File.read(File.join(root, "package.json"))).fetch("version")
[["submit", "tag", "v#{version}", true], ["upload", "branch", "main", false],
 ["submit", "tag", "v#{version}-wrong", false], ["export", "branch", "main", true]].each do |mode, type, ref, expected|
  env = { "SAFARI_MODE" => mode, "GITHUB_REF_TYPE" => type, "GITHUB_REF_NAME" => ref, "GITHUB_ENV" => File::NULL }
  output, status = Open3.capture2e(env, "/bin/bash", "-ec", gate, chdir: root)
  raise "Unexpected release gate result for #{mode} #{ref}: #{output}" unless status.success? == expected
end

module Spaceship
  module ConnectAPI
    AppStoreVersion = Struct.new(:version_string, :app_version_state, :get_build, :id) do
      def self.get(app_store_version_id:)
        raise "Wrong version ID" unless app_store_version_id == "draft"
        $confirmed
      end
    end
    def self.post_app_store_version(app_id:, attributes:)
      raise "Unexpected version creation" unless app_id == 42 &&
        attributes == { versionString: "1.2.3", platform: "MAC_OS" }
      $created = true
      $draft = AppStoreVersion.new("1.2.3", "PREPARE_FOR_SUBMISSION", nil, "draft")
    end
    App = Struct.new(:bundle_id, :id) do
      def get_app_store_versions(filter:, includes:)
        raise unless filter == { platform: "MAC_OS" } && includes.nil?
        $versions
      end
      def get_edit_app_store_version(platform:)
        raise unless platform == "MAC_OS"
        $draft
      end
      def self.find(id)
        new(id, 42)
      end
    end
    Build = Struct.new(:app_version, :version, :processing_state, :id) do
      def self.all(app_id:, platform:, version:, build_number:)
        raise "Wrong target" unless [app_id, platform, version, build_number] == [42, "MAC_OS", "1.2.3", "27"]
        [$results.shift].compact
      end
    end
  end
end

module UI
  def self.user_error!(message)
    raise message
  end
  def self.success(_message)
  end
end

def platform(name)
  raise unless name == :mac
  yield
end
def lane(name, &block)
  raise unless name == :safari_store
  $lane = block
end
def sleep(_seconds)
end
def app_store_connect_api_key(options)
  raise unless options[:is_key_content_base64]
  :test
end
def upload_to_app_store(options)
  $calls << options
end

load File.expand_path("../fastlane/Fastfile", __dir__)
def exercise(mode, results, error = nil, versions: [], retrying: false, confirmed: nil)
  ENV["GITHUB_RUN_ATTEMPT"] = retrying ? "2" : "1"
  resume = retrying && results.first
  $versions = versions
  $draft = versions.first
  $created = false
  $confirmed = confirmed || Spaceship::ConnectAPI::AppStoreVersion.new("1.2.3", "WAITING_FOR_REVIEW", results.last, "draft")
  ENV["SAFARI_MODE"] = mode
  $results = results
  $calls = []
  begin
    $lane.call
  rescue RuntimeError => e
    raise unless error && e.message.include?(error)
    raise if $created && !confirmed
    raise if !confirmed && $calls.any? { |c| c[:submit_for_review] }
    return
  end
  raise "Expected failure" if error
  raise unless $calls.all? { |c| c[:skip_app_version_update] }
  if resume
    raise if $calls.any? { |c| c[:pkg] }
    return if $calls.empty? && !$created
  else
    raise unless $calls.first[:pkg] && !$calls.first[:submit_for_review]
  end
  if mode == "submit"
    raise unless $calls.size == (resume ? 1 : 2) && $calls.last[:build_number] == "27" &&
      $calls.last[:skip_binary_upload] && $calls.last[:submit_for_review]
  else
    raise unless $calls.size == 1
  end
end

Dir.mktmpdir do |dir|
  ENV.update("GITHUB_WORKSPACE" => dir, "GITHUB_REF" => "refs/tags/v1.2.3",
             "SAFARI_BUNDLE_ID" => "test.app", "SAFARI_VERSION" => "1.2.3",
             "SAFARI_BUILD_NUMBER" => "27", "SAFARI_PKG" => File.join(dir, "test.pkg"),
             "ASC_KEY_ID" => "test", "ASC_ISSUER_ID" => "test", "ASC_KEY_BASE64" => "test")
  File.write(ENV["SAFARI_PKG"], "fixture")
  build = Spaceship::ConnectAPI::Build
  valid = build.new("1.2.3", "27", "VALID", "build-27")
  exercise("upload", [nil, valid])
  exercise("submit", [nil, build.new("1.2.3", "27", "PROCESSING"), valid])
  raise unless $calls.last[:skip_metadata] && $calls.last[:skip_screenshots]
  FileUtils.mkdir_p(File.join(dir, "fastlane/releases/1.2.3/metadata/en-US"))
  exercise("submit", [nil, valid])
  raise if $calls.last[:skip_metadata]
  exercise("submit", [valid], "already exists")
  store = Spaceship::ConnectAPI::AppStoreVersion
  older = build.new("1.2.2", "26", "VALID", "build-26")
  %w[WAITING_FOR_REVIEW IN_REVIEW READY_FOR_REVIEW].each do |state|
    pending = store.new("1.2.2", state, older, "previous")
    exercise("submit", [nil, valid], state, versions: [pending])
    raise unless $calls.size == 1 && $calls.first[:pkg]
  end
  mismatch = store.new("1.2.3", "WAITING_FOR_REVIEW", older, "draft")
  exercise("submit", [valid], "WAITING_FOR_REVIEW", versions: [mismatch], retrying: true)
  raise unless $calls.empty?
  pending = store.new("1.2.3", "WAITING_FOR_REVIEW", valid, "draft")
  exercise("submit", [valid], versions: [pending], retrying: true)
  raise unless $calls.empty?
  released = store.new("1.2.2", "READY_FOR_DISTRIBUTION", older, "previous")
  exercise("submit", [valid], versions: [released], retrying: true)
  raise unless $created && $calls.size == 1
  draft = store.new("1.2.3", "PREPARE_FOR_SUBMISSION", nil, "draft")
  exercise("submit", [valid], versions: [draft], retrying: true)
  raise if $created || $calls.size != 1
  exercise("submit", [nil, valid], "Could not confirm", confirmed: mismatch)
  exercise("submit", [nil, valid], "Could not confirm", confirmed: draft)
  exercise("submit", [nil, valid], "Could not confirm",
           confirmed: store.new("1.2.2", "WAITING_FOR_REVIEW", valid, "draft"))
  exercise("submit", [build.new("1.2.3", "27", "PROCESSING"), valid], retrying: true)
  raise unless $calls.size == 1 && $calls.first[:submit_for_review]
  exercise("submit", [nil, valid], "PREPARE_FOR_SUBMISSION",
           versions: [store.new("1.2.4", "PREPARE_FOR_SUBMISSION", nil, "different")])
  exercise("submit", [nil, build.new("1.2.3", "28", "VALID", "build-28")], "failed processing")
  exercise("submit", [nil, build.new("1.2.3", "27", "INVALID", "build-27")], "failed processing")
  exercise("submit", [], "timed out")
  ENV["GITHUB_REF"] = "refs/heads/main"
  exercise("submit", [], "Tag mismatch")
  puts "Safari submission checks passed"
end
