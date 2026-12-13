# SPDX-FileCopyrightText: None
# SPDX-License-Identifier: CC0-1.0

Code.require_file("license_review.exs", __DIR__)
Code.require_file("toolchain_review.exs", __DIR__)

try do
  args = System.argv()
  ReleaseLicenseReview.main(args)

  case args do
    ["prepare", out, _portable, repo, tag, commit] -> ReleaseToolchainReview.prepare(out, repo, tag, commit)
    _ -> :ok
  end
rescue
  error ->
    IO.puts(:stderr, "エラー: #{Exception.message(error)}")
    System.halt(1)
end
