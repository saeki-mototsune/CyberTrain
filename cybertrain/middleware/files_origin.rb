require "cybertrain/middleware"
require "cybertrain/file_url"
require "cybertrain/request_host"

module Cybertrain
  # Splits the application by hostname when Config#files_origin is set
  # (docs/design.md D195). A request for the files host is answered here,
  # before any subsystem's endpoint, the static files, the session and the
  # router: a GET or HEAD of a signed file URL (FileUrl) sends the file, the
  # health path goes on to HealthCheck, and everything else is a 404. No
  # session cookie is read or set there, so a file that a browser runs as a
  # page has nothing of the application's on its origin. On any other host
  # a signed file URL is not answered here and goes on to the router, which
  # has no such route.
  #
  # The host is Request#host, the Host header without its port, as
  # HostAuthorization compares it: X-Forwarded-Host is the client's to
  # write, and cookies do not tell ports apart.
  class FilesOrigin < Middleware
    def initialize(app, files_host, health_path)
      super(app)
      @files_host = files_host
      @health_path = health_path
    end

    def call(ctx)
      request = ctx.request
      return super unless files_host?(request.host)

      path = request.path
      safe = request.get? || request.head?
      return super if safe && !@health_path.empty? && path == @health_path

      prefix = FileUrl::PATH_PREFIX
      if safe && path.start_with?(prefix)
        FileUrl.answer_file(ctx, path[prefix.length, path.length - prefix.length].to_s)
      else
        ctx.response.reset_to(404, "Not Found")
      end
      nil
    end

    # "files.example." is the same name, written fully qualified.
    def files_host?(name)
      name == @files_host || name == "#{@files_host}."
    end
  end
end
