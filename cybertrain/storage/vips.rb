# Cybertrain::Storage::Vips -- libvips, opened at run time, for image
# variants (docs/design.md D177).
#
# libvips is not linked: the C below dlopen()s it the first time a variant
# is processed, so an application builds and runs without it, and only
# processing a variant needs it (Storage::Error says so when it is
# missing). The names tried are `Storage.libvips` when set (that path
# only), else libvips.so.42 (Linux) and libvips.42.dylib (macOS, also
# under /opt/homebrew/lib and /usr/local/lib). The library's ABI has been
# 42 since libvips 8.0; the functions used are in every 8.x from 8.6 on.
#
# What the C does with an image, in cybertrain_vips_transform:
#
# 1. vips_image_new_from_buffer reads the header only, and an image of more
#    than max_pixels is refused before a pixel is decoded (an "image bomb":
#    a small PNG of 50000 x 50000).
# 2. vips_thumbnail_buffer decodes with shrink-on-load, rotates by the
#    EXIF orientation, and resizes: mode 1 resize_to_limit (only down,
#    inside w x h), 2 resize_to_fit (up or down, inside), 3 resize_to_fill
#    (cover w x h, then crop at the centre), 0 no resize (a format change).
# 3. vips_image_write_to_buffer encodes as the suffix says (".png",
#    ".jpg", ".webp", ".gif") without the metadata (`keep=none` from
#    libvips 8.15, `strip` before it), so EXIF (a phone's GPS position)
#    does not reach the variant.
#
# vips_block_untrusted_set(TRUE) (libvips 8.13+) is called once at load:
# the loaders libvips marks unfuzzed are refused. The caller also sends
# only bytes that sniff as PNG, JPEG, GIF or WebP (Variant.process).
#
# The call is offloaded (docs/design.md D175's pool): resizing takes
# milliseconds of CPU, and the worker's other green threads run
# meanwhile. libvips is thread-safe. The FFI rule of spikes/NOTES.md
# (rule 15) applies: the out-parameter is a fresh malloc(8) per call.
require "cybertrain/static_binary"

module Cybertrain
  module Storage
    # See the file comment.
    # @api private
    module Vips
      # cybertrain_vips_open(path): 1 when libvips is open (now or before),
      # 0 when it could not be. The first call decides, under a mutex; a
      # later one answers what it decided. path "" tries the usual names.
      #
      # cybertrain_vips_transform(in, in_len, mode, w, h, suffix,
      # max_pixels, out_slot): the encoded bytes' count, their malloc'd
      # address in *out_slot; negative for -1 libvips missing, -2 not an
      # image libvips reads, -3 more pixels than max_pixels, -4 the resize
      # failed, -5 the encoding failed, -6 out of memory. w or h 0 is
      # "no bound" on that side.
      #
      # cybertrain_vips_error(): libvips' last message on this thread (or
      # dlerror's for the open), cleared once read.
      ffi_source <<~C
        #include <dlfcn.h>
        #include <pthread.h>
        #include <stdlib.h>
        #include <string.h>
        typedef int (*ct_vips_init_fn)(const char *);
        typedef int (*ct_vips_thumb_fn)(void *, size_t, void **, int, ...);
        typedef void *(*ct_vips_load_fn)(const void *, size_t, const char *, ...);
        typedef int (*ct_vips_dim_fn)(const void *);
        typedef int (*ct_vips_save_fn)(void *, const char *, void **, size_t *, ...);
        typedef int (*ct_vips_version_fn)(int);
        typedef const char *(*ct_vips_errbuf_fn)(void);
        typedef void (*ct_vips_void_fn)(void);
        typedef void (*ct_vips_ptr_fn)(void *);
        typedef void (*ct_vips_flag_fn)(int);
        static pthread_mutex_t ct_vips_lock = PTHREAD_MUTEX_INITIALIZER;
        static int ct_vips_tried = 0, ct_vips_ready = 0, ct_vips_keep = 0;
        static ct_vips_thumb_fn ct_vips_thumbnail;
        static ct_vips_load_fn ct_vips_load;
        static ct_vips_dim_fn ct_vips_width, ct_vips_height;
        static ct_vips_save_fn ct_vips_save;
        static ct_vips_errbuf_fn ct_vips_errbuf;
        static ct_vips_void_fn ct_vips_errclear;
        static ct_vips_ptr_fn ct_vips_unref, ct_vips_gfree;
        static __thread char ct_vips_message[512];
        static void ct_vips_note(const char *text) {
          if (!text) text = "";
          strncpy(ct_vips_message, text, sizeof(ct_vips_message) - 1);
          ct_vips_message[sizeof(ct_vips_message) - 1] = 0;
        }
        static void *ct_vips_dlopen(const char *path) {
          const char *names[] = { "libvips.so.42", "libvips.42.dylib",
                                  "/opt/homebrew/lib/libvips.42.dylib", "/usr/local/lib/libvips.42.dylib" };
          if (path && path[0]) {
            void *h = dlopen(path, RTLD_NOW | RTLD_LOCAL);
            if (!h) ct_vips_note(dlerror());
            return h;
          }
          for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
            void *h = dlopen(names[i], RTLD_NOW | RTLD_LOCAL);
            if (h) return h;
          }
          ct_vips_note("libvips.so.42 / libvips.42.dylib not found");
          return NULL;
        }
        long cybertrain_vips_open(const char *path) {
          pthread_mutex_lock(&ct_vips_lock);
          if (!ct_vips_tried) {
            ct_vips_tried = 1;
            void *h = ct_vips_dlopen(path);
            if (h) {
              ct_vips_init_fn init = (ct_vips_init_fn)dlsym(h, "vips_init");
              ct_vips_version_fn version = (ct_vips_version_fn)dlsym(h, "vips_version");
              ct_vips_flag_fn block = (ct_vips_flag_fn)dlsym(h, "vips_block_untrusted_set");
              ct_vips_thumbnail = (ct_vips_thumb_fn)dlsym(h, "vips_thumbnail_buffer");
              ct_vips_load = (ct_vips_load_fn)dlsym(h, "vips_image_new_from_buffer");
              ct_vips_width = (ct_vips_dim_fn)dlsym(h, "vips_image_get_width");
              ct_vips_height = (ct_vips_dim_fn)dlsym(h, "vips_image_get_height");
              ct_vips_save = (ct_vips_save_fn)dlsym(h, "vips_image_write_to_buffer");
              ct_vips_errbuf = (ct_vips_errbuf_fn)dlsym(h, "vips_error_buffer");
              ct_vips_errclear = (ct_vips_void_fn)dlsym(h, "vips_error_clear");
              ct_vips_unref = (ct_vips_ptr_fn)dlsym(h, "g_object_unref");
              ct_vips_gfree = (ct_vips_ptr_fn)dlsym(h, "g_free");
              if (!init || !version || !ct_vips_thumbnail || !ct_vips_load || !ct_vips_width || !ct_vips_height ||
                  !ct_vips_save || !ct_vips_errbuf || !ct_vips_errclear || !ct_vips_unref || !ct_vips_gfree) {
                ct_vips_note("the libvips opened lacks a function variants use (libvips 8.6 or later is needed)");
              } else if (init("cybertrain") != 0) {
                ct_vips_note(ct_vips_errbuf());
              } else {
                if (block) block(1);
                ct_vips_keep = version(0) > 8 || (version(0) == 8 && version(1) >= 15);
                ct_vips_ready = 1;
              }
            }
          }
          long ready = ct_vips_ready;
          pthread_mutex_unlock(&ct_vips_lock);
          return ready;
        }
        static long ct_vips_fail(long code) {
          ct_vips_note(ct_vips_errbuf());
          ct_vips_errclear();
          return code;
        }
        long cybertrain_vips_transform(const char *in, long in_len, long mode, long w, long h,
                                       const char *suffix, long max_pixels, void *out_slot) {
          if (!cybertrain_vips_open("")) return -1;
          void *probe = ct_vips_load(in, (size_t)in_len, "", NULL);
          if (!probe) return ct_vips_fail(-2);
          long pixels = (long)ct_vips_width(probe) * (long)ct_vips_height(probe);
          ct_vips_unref(probe);
          if (pixels > max_pixels) { ct_vips_note("the image has too many pixels"); return -3; }
          int width = w > 0 ? (int)w : 10000000, height = h > 0 ? (int)h : 10000000;
          int size = mode == 1 ? 2 : 0;
          int crop = mode == 3 ? 1 : 0;
          if (mode == 0) { width = 10000000; height = 10000000; size = 2; }
          void *image = NULL;
          if (ct_vips_thumbnail((void *)in, (size_t)in_len, &image, width, "height", height, "size", size,
                                "crop", crop, NULL) != 0) return ct_vips_fail(-4);
          char spec[32];
          strncpy(spec, suffix, 8);
          spec[8] = 0;
          strcat(spec, strcmp(suffix, ".gif") == 0 ? "" : (ct_vips_keep ? "[keep=none]" : "[strip]"));
          void *buf = NULL;
          size_t len = 0;
          int rc = ct_vips_save(image, spec, &buf, &len, NULL);
          ct_vips_unref(image);
          if (rc != 0) return ct_vips_fail(-5);
          char *copy = (char *)malloc(len ? len : 1);
          if (!copy) { ct_vips_gfree(buf); return -6; }
          memcpy(copy, buf, len);
          ct_vips_gfree(buf);
          *(char **)out_slot = copy;
          return (long)len;
        }
        const char *cybertrain_vips_error(void) {
          static __thread char copy[512];
          memcpy(copy, ct_vips_message, sizeof(copy));
          ct_vips_message[0] = 0;
          return copy;
        }
        const char *cybertrain_vips_bytes_at(void *ptr, long len) {
          sp_ffi_bin_len = (int)len;
          return (const char *)ptr;
        }
      C
      ffi_func :cybertrain_vips_open, [:str], :long
      ffi_func :cybertrain_vips_transform, [:str, :long, :long, :long, :long, :str, :long, :ptr], :long, offload: true
      ffi_func :cybertrain_vips_error, [], :str
      ffi_func :cybertrain_vips_bytes_at, [:ptr, :long], :binstr
      ffi_func :malloc, [:size_t], :ptr
      ffi_func :free, [:ptr], :void
      ffi_read_ptr :read_ptr, 0

      # Whether libvips could be opened (the first call opens it, from
      # `Storage.libvips` or the usual names).
      # @return [Boolean]
      def self.available?
        Vips.cybertrain_vips_open(Storage.libvips) == 1
      end

      # The image `data` resized and encoded.
      # @param data [String] PNG, JPEG, GIF or WebP bytes
      # @param mode [Integer] 0 none, 1 limit, 2 fit, 3 fill
      # @param width [Integer] 0 for no bound
      # @param height [Integer] 0 for no bound
      # @param suffix [String] ".png", ".jpg", ".webp" or ".gif"
      # @param max_pixels [Integer]
      # @return [String] the encoded bytes
      # @raise [Storage::Error] libvips is missing, or refused the image
      def self.transform(data, mode, width, height, suffix, max_pixels)
        opened = Vips.cybertrain_vips_open(Storage.libvips)
        if opened != 1
          raise Error, Vips.missing_message(StaticBinary.opens_libraries?, Vips.cybertrain_vips_error)
        end

        slot = Vips.malloc(8)
        n = Vips.cybertrain_vips_transform(data, data.bytesize, mode, width, height, suffix, max_pixels, slot)
        if n < 0
          Vips.free(slot)
          raise Error, "image variant failed (#{Vips.failure(n)}): #{Vips.cybertrain_vips_error}"
        end

        buf = Vips.read_ptr(slot)
        Vips.free(slot)
        bytes = Vips.cybertrain_vips_bytes_at(buf, n)
        Vips.free(buf)
        bytes.b
      end

      # Why no variant can be made: libvips did not open, or the binary is a
      # static one for Linux, which cannot open a library.
      # @api private
      def self.missing_message(opens_libraries, reason)
        unless opens_libraries
          return "image variants need libvips, which a static binary for Linux cannot open: " \
                 "make this application's with a plain `cybertrain build`"
        end

        "image variants need libvips (libvips.so.42 or libvips.42.dylib; " \
          "apt install libvips42t64, brew install vips): #{reason}"
      end

      # @api private
      def self.failure(code)
        case code
        when -1 then "libvips is missing"
        when -2 then "not an image libvips reads"
        when -3 then "more than #{Storage.variant_max_pixels} pixels"
        when -4 then "resize"
        when -5 then "encode"
        else "out of memory"
        end
      end
    end
  end
end
