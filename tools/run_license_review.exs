# SPDX-FileCopyrightText: None
# SPDX-License-Identifier: CC0-1.0

Code.require_file("license_review.exs", __DIR__)

try do
  ReleaseLicenseReview.main(System.argv())
rescue
  error ->
    IO.puts(:stderr, "エラー: #{Exception.message(error)}")
    System.halt(1)
end
