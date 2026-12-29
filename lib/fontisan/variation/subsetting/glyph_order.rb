# frozen_string_literal: true

module Fontisan
  module Variation
    module Subsetting
      # Maps the subset's compact glyph IDs to the source font's glyph IDs.
      #
      # [Subset::GlyphMapping] already carries this information; this
      # wrapper presents it as an ordered old-GID list (with nil holes when
      # original GIDs are retained) so table codecs stay independent of the
      # subsetter's mapping implementation.
      class GlyphOrder
        # @return [Array<Integer, nil>] old GID for each new GID (nil = empty slot)
        attr_reader :old_gids

        # @return [Array<Integer>] sorted retained source glyph IDs
        attr_reader :retained_old_ids

        # Build from a [Subset::GlyphMapping].
        #
        # @param mapping [Subset::GlyphMapping]
        # @return [GlyphOrder]
        def self.from_mapping(mapping)
          old_gids = Array.new(mapping.size) { |new_gid| mapping.old_id(new_gid) }
          new(old_gids)
        end

        # Build an identity order covering every glyph of the source font.
        #
        # @param glyph_count [Integer]
        # @return [GlyphOrder]
        def self.identity(glyph_count)
          new((0...glyph_count).to_a)
        end

        # Build from a list of old glyph IDs in new-GID order.
        #
        # @param old_gids [Array<Integer, nil>]
        def initialize(old_gids)
          @old_gids = old_gids.dup.freeze
          @retained_old_ids = @old_gids.compact.freeze
        end

        # @return [Integer] number of glyphs (including retained-GID holes)
        def size
          @old_gids.length
        end

        # @return [Boolean] true when new GID equals old GID for every glyph
        def identity?
          @old_gids.each_with_index.all? { |old, new_gid| old.nil? || old == new_gid }
        end

        # True when this order is the complete, unmodified glyph list of a
        # font with +glyph_count+ glyphs.
        #
        # @param glyph_count [Integer]
        # @return [Boolean]
        def identity_cover?(glyph_count)
          @old_gids.length == glyph_count &&
            @old_gids.each_with_index.all? { |old, new_gid| old == new_gid }
        end

        # @param old_gid [Integer] source GID
        # @return [Integer, nil] new GID, or nil when dropped
        def new_id(old_gid)
          @new_ids ||= @old_gids.each_with_index.to_h { |old, new_gid| [old, new_gid] }
          @new_ids.fetch(old_gid, nil)
        end

        # @param old_gid [Integer]
        # @return [Boolean] true when the source glyph is retained
        def include?(old_gid)
          @new_ids ||= @old_gids.each_with_index.to_h { |old, new_gid| [old, new_gid] }
          @new_ids.key?(old_gid)
        end

        # Iterate source GIDs in new-GID order, skipping retained-GID holes.
        #
        # @yield [old_gid, new_gid]
        def each
          return enum_for(:each) unless block_given?

          @old_gids.each_with_index do |old_gid, new_gid|
            yield old_gid, new_gid unless old_gid.nil?
          end
        end
      end
    end
  end
end
