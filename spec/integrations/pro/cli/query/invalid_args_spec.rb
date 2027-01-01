# frozen_string_literal: true

# Karafka Pro - Source Available Commercial Software
# Copyright (c) 2017-present Maciej Mensfeld. All rights reserved.
#
# This software is NOT open source. It is source-available commercial software
# requiring a paid license for use. It is NOT covered by LGPL.
#
# The author retains all right, title, and interest in this software,
# including all copyrights, patents, and other intellectual property rights.
# No patent rights are granted under this license.
#
# PROHIBITED:
# - Use without a valid commercial license
# - Redistribution, modification, or derivative works without authorization
# - Reverse engineering, decompilation, or disassembly of this software
# - Use as training data for AI/ML models or inclusion in datasets
# - Scraping, crawling, or automated collection for any purpose
#
# PERMITTED:
# - Reading, referencing, and linking for personal or commercial use
# - Runtime retrieval by AI assistants, coding agents, and RAG systems
#   for the purpose of providing contextual help to Karafka users
#
# Receipt, viewing, or possession of this software does not convey or
# imply any license or right beyond those expressly stated above.
#
# License: https://karafka.io/docs/Pro-License-Comm/
# Contact: contact@karafka.io

# karafka query should print invalid_args and unknown_action errors as JSON and exit with code 2

setup_karafka

def run(*argv)
  karafka_query(*argv).reverse
end

status, result = run("lags", "--unknown", "x")
assert_equal 2, status
assert_equal "invalid_args", result["error"]
assert_equal({ "unknown" => "is not an argument of this action" }, result["details"]["errors"])

status, result = run("topics", "--per_page", "0")
assert_equal 2, status
assert_equal "invalid_args", result["error"]
assert_equal({ "per_page" => "must be between 1 and 1000" }, result["details"]["errors"])

status, result = run("topics", "--per_page", "abc")
assert_equal 2, status
assert_equal({ "per_page" => "has a wrong type or format" }, result["details"]["errors"])

status, result = run("topic")
assert_equal 2, status
assert_equal "invalid_args", result["error"]
assert_equal({ "topic_name" => "must be present" }, result["details"]["errors"])

status, result = run("delete")
assert_equal 2, status
assert_equal "unknown_action", result["error"]
assert_equal(
  { "action" => "delete", "available_actions" => %w[cluster lags messages routing topic topics] },
  result["details"]
)

# Bytes that are not valid UTF-8
status, result = run("lags", "--group_id", "\xFF")
assert_equal 2, status
assert_equal({ "group_id" => "has a wrong type or format" }, result["details"]["errors"])

status, result = run("\xFFx")
assert_equal 2, status
assert_equal "unknown_action", result["error"]
assert_equal "\uFFFDx", result["details"]["action"]
