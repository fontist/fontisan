# frozen_string_literal: true

# Facts goldens (fontist/fontisan#576). `corpus:facts:verify` compares only and
# never writes; `corpus:facts:regenerate` rewrites and is explicit.
namespace :corpus do
  namespace :facts do
    desc "Compare corpus/goldens/facts with fresh Reference.facts output (TIER=ci|large); never writes"
    task verify: "corpus:fetch" do
      require_relative "../scripts/corpus/generate_facts_goldens"
      tier = ENV.fetch("TIER", "ci")
      problems = FactsGoldens.verify(tier)
      abort "[corpus:facts:verify] #{problems.size} problem(s):\n  #{problems.join("\n  ")}" unless problems.empty?

      puts "[corpus:facts:verify] tier #{tier}: #{FactsGoldens.entries(tier).size} facts goldens match"
    end

    desc "Rewrite the facts goldens (TIER=ci|large); review the diff"
    task regenerate: "corpus:fetch" do
      require_relative "../scripts/corpus/generate_facts_goldens"
      tier = ENV.fetch("TIER", "ci")
      puts "[corpus:facts:regenerate] wrote #{FactsGoldens.write(tier)} goldens (tier #{tier})"
    end
  end
end
