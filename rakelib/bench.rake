# frozen_string_literal: true

desc "Run the reference corpus benches (ci tier), print the report and write BENCHMARKS.md"
task bench: "corpus:fetch" do
  root = File.expand_path("..", __dir__)
  ok = system(RbConfig.ruby, File.join(root, "benchmark/ci_gate.rb"), "--mode", "report",
              "--write", File.join(root, "BENCHMARKS.md"))
  abort "bench failed" unless ok
end

desc "Run the head-to-head competitor matrix against fontTools, HarfBuzz and fontkit"
task competitors: "corpus:fetch" do
  root = File.expand_path("..", __dir__)
  ok = system(RbConfig.ruby, File.join(root, "benchmark/competitor_matrix.rb"))
  abort "competitor matrix failed" unless ok
end
