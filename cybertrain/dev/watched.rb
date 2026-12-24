module Cybertrain
  module Dev
    # The files whose changes trigger a rebuild. Views are not among them:
    # the template engine rereads those by itself in development. The asset
    # roots are: gen digests them, so a saved stylesheet gets a new digest
    # (config/importmap.rb is under config/**/*.rb). So are the
    # dictionaries, which gen compiles into gen/locales.rb. In a file of their own
    # so that a test of the watcher can read them without the rest of
    # cybertrain/dev (Reexec's FFI does not load under CRuby).
    WATCHED = ["app/**/*.rb", "config/**/*.rb", "db/schema.rb", "gen/**/*.rb", "app/assets/**/*", "app/javascript/**/*",
               "vendor/javascript/**/*", "config/locales/**/*.yml"]

    # Matched by WATCHED but never a reason to rebuild: gen/views.rb and
    # gen/public.rb are empty tables in development, and `cybertrain build`
    # fills and restores them while a development server may be running.
    # gen/tests.rb and
    # gen/test/ are the test bundle's (D83): `cybertrain test` beside a
    # running server writes them, and no application binary loads them. An
    # entry that ends in "/" stands for everything under that directory.
    IGNORED = ["gen/views.rb", "gen/public.rb", "gen/tests.rb", "gen/test/"]
  end
end
