# frozen_string_literal: true

# Run: ruby ci/version_json_test.rb
require_relative "../lib/version_json"

def expect(env, want)
  %w(RELEASE_VERSION BUILD_COMMIT BUILD_URL).each { |k| ENV.delete(k) }
  ENV.update(env)
  status, headers, body = VersionJson.call({})
  got = [status, headers["cache-control"], JSON.parse(body.join)]
  abort "got #{got}, want #{want}" unless got == [200, "no-store", want]
end

expect({ "RELEASE_VERSION" => "v1.0.0", "BUILD_COMMIT" => "abc", "BUILD_URL" => "https://ci.test/1" },
       { "version" => "v1.0.0", "commit" => "abc", "build" => "https://ci.test/1" })
expect({ "RELEASE_VERSION" => "", "BUILD_COMMIT" => "abc" }, { "version" => "dev", "commit" => "abc", "build" => "" })
puts "version_json: ok"
