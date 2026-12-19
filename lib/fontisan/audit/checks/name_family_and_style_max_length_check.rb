# frozen_string_literal: true

module Fontisan
  module Audit
    module Checks
      # Combined lengths in the name table must stay within the limits old
      # text engines tolerate:
      #   - name ID 4 (Full Font Name, RIBBI suffix stripped): 32
      #   - name ID 6 (PostScript Name): 27 (warning)
      #   - variable font instance names ("Family Instance"): 32
      #
      # Port of Fontspector's `name/family_and_style_max_length` check.
      class NameFamilyAndStyleMaxLengthCheck < Check
        FULL_NAME_LIMIT = 32
        POSTSCRIPT_NAME_LIMIT = 27
        INSTANCE_NAME_LIMIT = 32

        RIBBI_SUFFIXES = [" Regular", " Bold Italic", " Bold", " Italic"].freeze

        def self.call(font)
          return [] unless font.has_table?("name")

          name = font.table("name")
          return [] unless name

          name.decode_all_strings
          issues = []
          issues.concat(check_full_name(name))
          issues.concat(check_postscript_name(name))
          issues.concat(check_fvar_instances(font, name)) if font.has_table?("fvar")
          issues
        end

        def self.check_full_name(name)
          name.name_records.filter_map do |rec|
            next unless rec.name_id == Tables::Name::FULL_NAME

            text = strip_ribbi(rec.string.to_s)
            next if text.length <= FULL_NAME_LIMIT

            too_long = text.length - FULL_NAME_LIMIT
            issue(severity: :error,
                  message: "Name ID 4 'Full Font Name' exceeds #{FULL_NAME_LIMIT} " \
                           "characters (#{too_long} characters too long). This has " \
                           "been found to cause problems with the dropdown menu in " \
                           "old versions of Microsoft Word as well as shaping issues " \
                           "for some accented letters in Microsoft Word on Windows " \
                           "10 and 11.",
                  location: "name.nameID.4")
          end
        end
        private_class_method :check_full_name

        def self.check_postscript_name(name)
          name.name_records.filter_map do |rec|
            next unless rec.name_id == Tables::Name::POSTSCRIPT_NAME

            text = rec.string.to_s
            next if text.length <= POSTSCRIPT_NAME_LIMIT

            too_long = text.length - POSTSCRIPT_NAME_LIMIT
            issue(severity: :warning,
                  message: "Name ID 6 'PostScript Name' exceeds " \
                           "#{POSTSCRIPT_NAME_LIMIT} characters (#{too_long} " \
                           "characters too long). This has been found to cause " \
                           "problems with PostScript printers, especially on Mac " \
                           "platforms.",
                  location: "name.nameID.6")
          end
        end
        private_class_method :check_postscript_name

        def self.check_fvar_instances(font, name)
          fvar = font.table("fvar")
          return [] unless fvar

          families = by_platform(name, Tables::Name::FAMILY)
          typo_families = by_platform(name, Tables::Name::PREFERRED_FAMILY)
          instances = fvar.instances
          issues = []
          instances.each do |instance|
            subfamily_id = instance[:name_id]
            name.name_records.each do |rec|
              next unless rec.name_id == subfamily_id

              key = [rec.platform_id, rec.encoding_id, rec.language_id]
              family = typo_families[key] || families[key]
              next unless family

              full = "#{family} #{rec.string}"
              next if full.length <= INSTANCE_NAME_LIMIT

              too_long = full.length - INSTANCE_NAME_LIMIT
              issues << issue(severity: :error,
                              message: "Variable font instance name '#{full}' " \
                                       "formed by space-separated concatenation " \
                                       "of font family name (nameID 1) and " \
                                       "instance subfamily nameID " \
                                       "#{subfamily_id} exceeds " \
                                       "#{INSTANCE_NAME_LIMIT} characters " \
                                       "(#{too_long} characters too long). This " \
                                       "has been found to cause shaping issues " \
                                       "for some accented letters in Microsoft " \
                                       "Word on Windows 10 and 11.",
                              location: "fvar.instance")
            end
          end
          issues
        end
        private_class_method :check_fvar_instances

        def self.by_platform(name, name_id)
          name.name_records.each_with_object({}) do |rec, map|
            next unless rec.name_id == name_id

            map[[rec.platform_id, rec.encoding_id, rec.language_id]] =
              rec.string.to_s
          end
        end
        private_class_method :by_platform

        def self.strip_ribbi(text)
          RIBBI_SUFFIXES.reduce(text) { |acc, suffix| acc.sub(suffix, "") }
        end
        private_class_method :strip_ribbi

        def self.code
          :"name/family_and_style_max_length"
        end
      end
    end
  end
end
