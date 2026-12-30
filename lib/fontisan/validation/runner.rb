# frozen_string_literal: true

module Fontisan
  module Validation
    # Resolves profiles and runs their requirements against a loaded font.
    # Mirrors `crates/fontisan/src/validation/mod.rs`.
    #
    # @example Run the default profile
    #   Fontisan::Validation::Runner.validate(font).issues
    #
    # @example Run a named profile
    #   Fontisan::Validation::Runner.validate(font, profile: :fontspector).issues
    module Runner
      # The outcome of running a profile: the issues and one check result per
      # requirement (requirement id, passed, severity, messages).
      Result = Struct.new(:issues, :check_results, keyword_init: true)

      class << self
        # @return [Array<String>] every profile name
        def profile_names
          registry.keys
        end

        # @return [Boolean] whether `name` is a registered profile
        def profile?(name)
          registry.key?(name.to_s)
        end

        # The profile by name with its imports composed: imported requirements
        # come first (depth-first), and the first requirement wins by id.
        #
        # @param name [String, Symbol]
        # @return [Profile]
        # @raise [ArgumentError] for an unknown profile or a broken import
        def profile(name)
          key = name.to_s
          source = registry[key]
          raise ArgumentError, "Unknown profile: #{key}" unless source

          resolved = Profile.new(
            name: source.name,
            description: source.description,
            import: source.import,
            loading_mode: source.loading_mode,
            severity_threshold: source.severity_threshold,
          )
          resolved.requirements = requirements_for(key)
          resolved
        end

        # The composed requirement list of `name`.
        #
        # @param name [String, Symbol]
        # @return [Array<Requirement>]
        # @raise [ArgumentError] for an unknown profile or a broken import
        def requirements_for(name, stack = [])
          key = name.to_s
          source = registry[key]
          raise ArgumentError, "Unknown profile: #{key}" unless source
          if stack.include?(key)
            raise ArgumentError,
                  "profile import cycle: #{(stack + [key]).join(' -> ')}"
          end

          out = []
          seen = {}
          (source.import || []).each do |imp|
            unless registry.key?(imp.to_s)
              raise ArgumentError,
                    "profile #{key} imports unknown profile #{imp}"
            end
            requirements_for(imp, stack + [key]).each do |req|
              out << req unless seen[req.id]
              seen[req.id] = true
            end
          end
          (source.requirements || []).each do |req|
            out << req unless seen[req.id]
            seen[req.id] = true
          end
          out
        end

        # Run the `profile` requirements against `font`.
        #
        # A requirement that raises becomes the fatal issue
        # `Check <id> failed to execute: <class>: <message>`, the audit
        # runner's wrap.
        #
        # @param font [Fontisan::SfntFont]
        # @param profile [String, Symbol]
        # @return [Result]
        # @raise [ArgumentError] for an unknown profile
        def validate(font, profile: :default, context: nil)
          if context
            return Fontisan.with_context(context) do
              validate(font, profile: profile)
            end
          end

          validate_requirements(font, requirements_for(profile))
        end

        # Run an explicit requirement list against `font`.
        #
        # @param font [Fontisan::SfntFont]
        # @param requirements [Array<Requirement>]
        # @return [Result]
        def validate_requirements(font, requirements)
          issues = []
          check_results = requirements.map do |req|
            req_issues = evaluate(font, req)
            issues.concat(req_issues)
            Models::ValidationReport::CheckResult.new(
              check_id: req.id,
              passed: req_issues.empty?,
              severity: req.severity.to_s,
              messages: req_issues.map(&:message),
              table: nil,
              field: nil,
            )
          end
          Result.new(issues: issues, check_results: check_results)
        end

        # The issues of the `profile` requirements only.
        #
        # @return [Array<Models::ValidationReport::Issue>]
        def issues_for(font, profile: :default, context: nil)
          if context
            return Fontisan.with_context(context) do
              issues_for(font, profile: profile)
            end
          end

          validate(font, profile: profile).issues
        end

        # Run `profile` and build the `Models::ValidationReport` for the CLI
        # and `Fontisan.validate`: issues, summary, check results, status.
        #
        # @return [Models::ValidationReport]
        def report(font, profile: :default, font_path: "unknown", context: nil)
          if context
            return Fontisan.with_context(context) do
              report(font, profile: profile, font_path: font_path)
            end
          end

          result = validate(font, profile: profile)
          report = Models::ValidationReport.new(
            font_path: font_path,
            valid: true,
            profile: profile.to_s,
          )
          result.issues.each do |issue|
            case issue.severity
            when "error", "fatal"
              report.add_error(issue.category, issue.message, issue.location)
            when "warning"
              report.add_warning(issue.category, issue.message, issue.location)
            when "info"
              report.add_info(issue.category, issue.message, issue.location)
            end
          end
          report.check_results = result.check_results
          report.checks_performed = result.check_results.map(&:check_id)
          report.status =
            if report.has_errors?
              "invalid"
            elsif report.has_warnings?
              "valid_with_warnings"
            else
              "valid"
            end
          report
        end

        private

        def evaluate(font, req)
          req.evaluate(font) || []
        rescue StandardError => e
          [Models::ValidationReport::Issue.new(
            severity: "fatal",
            category: req.id,
            message: "Check #{req.id} failed to execute: #{e.class}: #{e.message}",
            location: nil,
          )]
        end

        # Every profile YAML, parsed once at load. The file's top-level code
        # runs in the main Ractor (also when an autoload is first triggered
        # from a worker Ractor), so the registry can be built shareable here.
        def registry
          REGISTRY
        end

        public

        def build_registry
          Dir.glob(File.join(Profile::PROFILES_DIR, "*.yml")).to_h do |path|
            profile = Profile.from_yaml(File.read(path))
            [profile.name, profile]
          end.freeze
        end
      end
    end

    REGISTRY = RactorSupport.shareable(Runner.build_registry).freeze
  end
end
