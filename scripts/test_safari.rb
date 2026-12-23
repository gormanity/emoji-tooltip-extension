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
    App = Struct.new(:bundle_id, :id) do
      def self.find(id)
        new(id, 42)
      end
    end
    Build = Struct.new(:app_version, :version, :processing_state) do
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
def exercise(mode, results, error = nil)
  ENV["SAFARI_MODE"] = mode
  $results = results
  $calls = []
  begin
    $lane.call
  rescue RuntimeError => e
    raise unless error && e.message.include?(error)
    raise if $calls.any? { |c| c[:submit_for_review] }
    return
  end
  raise "Expected failure" if error
  raise unless $calls.first[:pkg] && !$calls.first[:submit_for_review]
  if mode == "submit"
    raise unless $calls.size == 2 && $calls.last[:build_number] == "27" &&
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
  valid = build.new("1.2.3", "27", "VALID")
  exercise("upload", [nil, valid])
  exercise("submit", [nil, build.new("1.2.3", "27", "PROCESSING"), valid])
  raise unless $calls.last[:skip_metadata] && $calls.last[:skip_screenshots]
  FileUtils.mkdir_p(File.join(dir, "fastlane/releases/1.2.3/metadata/en-US"))
  exercise("submit", [nil, valid])
  raise if $calls.last[:skip_metadata]
  exercise("submit", [valid], "already exists")
  exercise("submit", [nil, build.new("1.2.3", "28", "VALID")], "failed processing")
  exercise("submit", [nil, build.new("1.2.3", "27", "INVALID")], "failed processing")
  exercise("submit", [], "timed out")
  ENV["GITHUB_REF"] = "refs/heads/main"
  exercise("submit", [], "Tag mismatch")
  puts "Safari submission checks passed"
end
