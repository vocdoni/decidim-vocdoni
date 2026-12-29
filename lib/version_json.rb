# frozen_string_literal: true

require "json"

# Rack app of GET /version.json, which vocdoni-infra's drift check reads. The release comes from the deploy
# (RELEASE_VERSION); the commit and its CI run are built into the image.
module VersionJson
  def self.call(_env)
    release = ENV.fetch("RELEASE_VERSION", "")
    body = {
      version: release.empty? ? "dev" : release,
      commit: ENV.fetch("BUILD_COMMIT", ""),
      build: ENV.fetch("BUILD_URL", "")
    }
    [200, { "content-type" => "application/json", "cache-control" => "no-store" }, [JSON.generate(body)]]
  end
end
