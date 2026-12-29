# frozen_string_literal: true

module Fontisan
  module Ufo
    # Reads a UFO source directory into a typed Fontisan::Ufo::Font.
    #
    # Reads, in order:
    #   - `metainfo.plist`        (UFO version stamp; informational)
    #   - `fontinfo.plist`         (Info)
    #   - `layercontents.plist`    (layer ordering; optional in UFO 3)
    #   - `glyphs/contents.plist`  (default-layer glyph order)
    #   - `glyphs/<layer>/<name>.glif`  (per-glyph XML)
    #   - `kerning.plist`          (Kerning)
    #   - `features.fea`           (Features)
    #   - `lib.plist`              (Lib)
    #
    # Phase 1 reads `fontinfo.plist` + `glyphs/contents.plist` +
    # minimal `.glif` (name, advance, unicodes). Full `.glif`
    # decoding (contours, components, anchors) lands when the
    # compiler layer is built.
    class Reader
      attr_reader :font

      def initialize(font)
        @font = font
        @layer_dirs = {}
      end

      # @return [Fontisan::Ufo::Font]
      def read
        read_metainfo
        read_fontinfo
        read_layercontents
        read_glyphs_contents
        read_kerning
        read_groups
        read_features
        read_lib
        read_images
        @font
      end

      private

      def read_metainfo
        path = join(@font.path, "metainfo.plist")
        return unless File.exist?(path)

        data = Plist.parse(File.read(path))
        @font.ufo_version = data["formatVersion"]
      end

      def read_fontinfo
        path = join(@font.path, "fontinfo.plist")
        return unless File.exist?(path)

        data = Plist.parse(File.read(path))
        @font.info = Info.new(data)
      end

      def read_layercontents
        # layercontents.plist is optional in UFO 3; default layer is
        # always present via LayerSet#initialize.
        path = join(@font.path, "layercontents.plist")
        return unless File.exist?(path)

        order = Plist.parse(File.read(path))
        order.each do |entry|
          if entry.is_a?(Array)
            # UFO 3 spec: [layerName, directoryName], with the
            # directory relative to the UFO root.
            layer_name = entry[0]
            @font.layers.add(layer_name)
            @layer_dirs[layer_name.to_s] = entry[1].to_s if entry[1]
          else
            # Plain list of layer names (older fontisan writer shape).
            @font.layers.add(entry)
          end
        end
      end

      def read_glyphs_contents
        # Each layer's glyphs may live under `glyphs/<layer_name>/` (UFO 3)
        # or directly under `glyphs/` (UFO 2, single-layer case), or in a
        # directory named by layercontents.plist.
        @font.layers.each do |layer|
          glyph_dir = layer_directory(layer)
          contents_path = join(glyph_dir, "contents.plist")
          next unless File.exist?(contents_path)

          order = Plist.parse(File.read(contents_path))

          # UFO 2 contents.plist is Hash<glyph_name, glif_filename>.
          # UFO 3 contents.plist can be Array<glif_filename> or
          # Array<Hash<glif_filename, glyph_name>>. Normalize to
          # Hash<glyph_name, glif_filename>.
          entries =
            case order
            when Hash then order
            when Array
              if order.first.is_a?(Hash)
                order.reduce({}) { |h, pair| h.merge(pair) }
              else
                order.to_h do |filename|
                  [File.basename(filename, ".glif"), filename]
                end
              end
            else
              raise "unsupported contents.plist format: #{order.class}"
            end

          entries.each_value do |glif_filename|
            glif_path = join(glyph_dir, glif_filename)
            next unless File.exist?(glif_path)

            layer.add(Glyph.from_glif(File.read(glif_path)))
          end
        end
      end

      # Resolve the directory holding a layer's contents.plist and .glif
      # files: the layercontents.plist directory when present, otherwise
      # the `glyphs/<layer>` subdirectory (if it exists), otherwise the
      # shared `glyphs` directory.
      def layer_directory(layer)
        dir = @layer_dirs[layer.name]
        return join(@font.path, dir) if dir

        subdir = join(@font.path, "glyphs", layer.name)
        return subdir if Dir.exist?(subdir)

        join(@font.path, "glyphs")
      end

      def read_kerning
        path = join(@font.path, "kerning.plist")
        return unless File.exist?(path)

        data = Plist.parse(File.read(path))
        @font.kerning = Kerning.new(data)
      end

      def read_groups
        path = join(@font.path, "groups.plist")
        return unless File.exist?(path)

        data = Plist.parse(File.read(path))
        @font.groups = Groups.new(data)
      end

      def read_features
        path = join(@font.path, "features.fea")
        return unless File.exist?(path)

        @font.features = Features.new(text: File.read(path))
      end

      def read_lib
        path = join(@font.path, "lib.plist")
        return unless File.exist?(path)

        data = Plist.parse(File.read(path))
        @font.lib = Lib.new(data)
      end

      def read_images
        dir = join(@font.path, "images")
        return unless File.directory?(dir)

        @font.images = ImageSet.load_from_dir(dir)
      end

      def join(*parts)
        File.join(*parts)
      end
    end
  end
end
