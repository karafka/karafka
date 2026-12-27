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
# imply any license or right beyond what is expressly stated above.
#
# License: https://karafka.io/docs/Pro-License-Comm/
# Contact: contact@karafka.io

require "strscan"

module Karafka
  module Pro
    module Routing
      module Features
        module ConsumerGroups
          class Patterns < Base
            # Finds pattern syntax that the engine evaluating the subscription reads differently
            # than Ruby does.
            #
            # Only `Regexp#source` reaches the engine, so the regexp options do not travel with it.
            # Under the classic protocol librdkafka compiles that source with
            # `regcomp(REG_EXTENDED)` from the libc of the host (`rd_regex_comp`, `rdregex.c`);
            # the precompiled `karafka-rdkafka` gems link that libc `regcomp`, and librdkafka
            # falls back to the engine bundled with it only on Windows or on a build with
            # `RDKAFKA_DISABLE_REGEX_EXT`. Under the `consumer` (KIP-848) protocol the broker
            # matches it with RE2/J. Where an engine and Ruby disagree, a topic can match there
            # and not in Ruby, and the subscription group then resets on it in a loop.
            #
            # We report a construct when, for the protocol, an engine can then match other topics
            # than Ruby or reject a subscription Ruby accepts, because the app cannot know which
            # engine it will meet. A construct an engine reads differently but that matches the
            # same topics, like a lazy `*?` on libc, is not reported.
            #
            # The check is not complete: a rare construct an engine reads differently can stay
            # silent. The classic rows come from glibc, the libc of the Linux hosts Karafka runs
            # on; another libc can read more syntax differently than Ruby does.
            class SyntaxChecker
              # Escapes glibc reads the same way Ruby does outside of a bracket class
              CLASSIC_SAFE = %w[w W s S b B].freeze

              # Escapes RE2/J reads the same way Ruby does outside of a bracket class. The ones
              # with a rule of their own (`\d \D \A \z \Z \h \H \p \P`) are not listed here.
              CONSUMER_SAFE = %w[a f n r t v x 0].freeze

              # Escapes RE2/J reads the same way Ruby does inside a bracket class
              CONSUMER_CLASS_SAFE = %w[a f n r t v x 0 d D w W s S].freeze

              # Flags RE2/J accepts in an inline group. Ruby rejects `s` and `U`, so a source
              # Ruby accepted can never carry them
              CONSUMER_FLAGS = %w[i m].freeze

              # POSIX-style property names RE2/J rejects while Ruby reads them as the class it
              # names. RE2/J rejects more of the names Ruby accepts, like `\p{Letter}` or
              # `\p{lu}`: those are not reported
              POSIX_PROPERTIES = %w[
                ALNUM ALPHA BLANK CNTRL DIGIT GRAPH LOWER PRINT PUNCT SPACE UPPER XDIGIT WORD
                ASCII
              ].freeze

              # Safe forms of the syntax that has one, keyed by the reported syntax. Where the
              # safe form would depend on the rest of the pattern there is none: no advice is
              # better than wrong advice
              SUGGESTIONS = {
                "\\d" => "[0-9]",
                "\\D" => "[^0-9]",
                "\\z" => "$",
                "\\Z" => "$",
                "\\h" => "[0-9a-fA-F]",
                "\\H" => "[^0-9a-fA-F]",
                "\\d in []" => "0-9",
                "\\w in []" => "a-zA-Z0-9_",
                "\\h in []" => "0-9a-fA-F"
              }.freeze

              private_constant :CLASSIC_SAFE, :CONSUMER_SAFE, :CONSUMER_CLASS_SAFE,
                :CONSUMER_FLAGS, :POSIX_PROPERTIES, :SUGGESTIONS

              # Checks one pattern regexp for the given group protocol
              #
              # @param regexp [Regexp] regexp of the pattern as the user wrote it
              # @param protocol [Symbol] `:classic` for the classic protocol, `:consumer` for the
              #   `consumer` (KIP-848) one
              # @return [Array<Hash>] findings in the order they appear in the source, each with
              #   `:syntax` and `:suggestion`. `:suggestion` is `nil` when no safe form exists.
              def call(regexp, protocol)
                findings = []
                options = regexp.options
                extended = (options & Regexp::EXTENDED) == Regexp::EXTENDED
                ignorecase = (options & Regexp::IGNORECASE) == Regexp::IGNORECASE

                # The options never reach the engines: only the source does
                if extended
                  findings << finding("/x", "remove the spaces and comments the flag adds")
                end
                findings << finding("/i", "spell both cases, e.g. [Aa]") if ignorecase

                # With /x the source holds whitespace and comments the engines do not skip, so
                # scanning it further would report on text that is not part of the pattern
                return findings.freeze if extended

                scan(regexp.source, protocol, findings)

                findings.uniq.freeze
              end

              private

              # Walks the source left to right and collects what an engine reads differently
              #
              # @param source [String] regexp source
              # @param protocol [Symbol] `:classic` or `:consumer`
              # @param findings [Array<Hash>] findings collector
              def scan(source, protocol, findings)
                scanner = StringScanner.new(source)
                in_class = false
                # A `]` right after `[` or `[^` is a member of the class, not its end
                literal_close = false

                until scanner.eos?
                  # A doubled backslash is one literal backslash in every engine, so it must never
                  # let the character after it look like an escape
                  if scanner.scan("\\\\")
                    literal_close = false
                    next
                  end

                  if scanner.scan("\\")
                    literal_close = false
                    check_escape(scanner, protocol, findings, in_class)
                    next
                  end

                  if in_class
                    if scanner.scan("]")
                      in_class = false unless literal_close
                      literal_close = false
                      next
                    end

                    literal_close = false

                    if (posix = scanner.scan(/\[:\^?[a-z]+:\]/))
                      check_posix_class(posix, protocol, findings)
                      next
                    end

                    scanner.getch
                    next
                  end

                  if scanner.scan(/\[\^?/)
                    in_class = true
                    literal_close = true
                    next
                  end

                  if scanner.scan("(?")
                    check_group(scanner, protocol, findings)
                    next
                  end

                  if (repeat = scanner.scan(/\{(?:\d+,\d*|,\d+|\d+)\}/))
                    check_repeat(repeat, scanner, protocol, findings)
                    next
                  end

                  if (repeat = scanner.scan(/[*+?]/))
                    check_repeat(repeat, scanner, protocol, findings)
                    next
                  end

                  scanner.getch
                end
              end

              # Reads the escape after a backslash and reports what an engine reads differently
              #
              # @param scanner [StringScanner] scanner placed right after the backslash
              # @param protocol [Symbol] `:classic` or `:consumer`
              # @param findings [Array<Hash>] findings collector
              # @param in_class [Boolean] are we inside a bracket class
              def check_escape(scanner, protocol, findings, in_class)
                char = scanner.getch
                # A trailing backslash cannot come from a regexp Ruby accepted
                return if char.nil?

                return check_class_escape(scanner, char, protocol, findings) if in_class

                case char
                when "d", "D"
                  # glibc compiles them as the letter itself, RE2/J as the class Ruby means
                  add(findings, protocol, "\\#{char}", :classic)
                when "A"
                  # glibc reads it as the letter. Dropping it is not a safe form: the
                  # subscription is anchored with a leading `^`, so in `a|\Ab` the second
                  # branch would then match anywhere
                  add(findings, protocol, "\\A", :classic, suggestion: "^")
                when "z"
                  add(findings, protocol, "\\z", :classic)
                when "Z", "h", "H"
                  # glibc reads them as letters, RE2/J rejects them
                  add(findings, protocol, "\\#{char}", :classic, :consumer)
                when "p", "P"
                  check_property(scanner, char, protocol, findings)
                when *CLASSIC_SAFE
                  nil
                when /[1-9]/
                  if (octal = scan_octal(scanner, char))
                    # glibc has no octal escapes: it takes the first digit as a backreference
                    add(findings, protocol, "\\#{octal}", :classic)
                  else
                    # A backreference: glibc reads it as Ruby does, RE2/J rejects it
                    add(findings, protocol, "\\#{char}", :consumer)
                  end
                when /[a-z0-9]/i
                  add(findings, protocol, "\\#{char}", :classic)
                  unless CONSUMER_SAFE.include?(char)
                    add(findings, protocol, "\\#{char}", :consumer)
                  end
                end
              end

              # Consumes the rest of an octal escape of two or three digits. RE2/J reads those the
              # way Ruby does, but rejects an escape of one digit. In a pattern with ten or more
              # groups Ruby can read `\10` as a backreference: that stays silent on `consumer`
              #
              # @param scanner [StringScanner] scanner placed right after the first digit
              # @param char [String] the first digit
              # @return [String, nil] all the digits or nil when it is not such an escape
              def scan_octal(scanner, char)
                return unless char.match?(/[1-7]/) && (rest = scanner.scan(/[0-7]{1,2}/))

                "#{char}#{rest}"
              end

              # Reads a `\p{}` or `\P{}` and reports what an engine reads differently
              #
              # glibc has no property escapes, so the classic report keeps the bare escape. RE2/J
              # rejects some because of the name, so the consumer report has the name. Only the
              # POSIX-style names are reported there
              #
              # @param scanner [StringScanner] scanner placed right after the `\p` or `\P`
              # @param char [String] `p` or `P`
              # @param protocol [Symbol] `:classic` or `:consumer`
              # @param findings [Array<Hash>] findings collector
              # @param place [String] what the report says about the place of the escape
              def check_property(scanner, char, protocol, findings, place = "")
                add(findings, protocol, "\\#{char}#{place}", :classic)

                return unless (body = scanner.check(/\{\^?[a-zA-Z]+\}/))
                return unless POSIX_PROPERTIES.include?(body.delete("{}^").upcase)

                add(findings, protocol, "\\#{char}#{body}#{place}", :consumer)
              end

              # Reads an escape inside a bracket class
              #
              # glibc takes every backslash there as a literal backslash, so only an escape that
              # just adds a backslash to the set is safe: no topic name holds a backslash.
              #
              # @param scanner [StringScanner] scanner placed right after the backslash
              # @param char [String] escaped character
              # @param protocol [Symbol] `:classic` or `:consumer`
              # @param findings [Array<Hash>] findings collector
              def check_class_escape(scanner, char, protocol, findings)
                case char
                when "]"
                  add(
                    findings,
                    protocol,
                    "\\] in []",
                    :classic,
                    suggestion: "put ] first in the class"
                  )
                when "-"
                  # Only a `-` before the closing `]` stays a plain dash for glibc, anywhere else
                  # it opens a range starting at the backslash
                  return if scanner.match?(/\]/)

                  add(
                    findings,
                    protocol,
                    "\\- in []",
                    :classic,
                    suggestion: "put - last in the class"
                  )
                when "p", "P"
                  check_property(scanner, char, protocol, findings, " in []")
                when /[1-7]/
                  if (octal = scan_octal(scanner, char))
                    add(findings, protocol, "\\#{octal} in []", :classic)
                  else
                    add(findings, protocol, "\\#{char} in []", :classic, :consumer)
                  end
                when "8", "9"
                  # Ruby takes it as the digit and RE2/J rejects it
                  add(findings, protocol, "\\#{char} in []", :consumer)
                when *CONSUMER_CLASS_SAFE
                  add(findings, protocol, "\\#{char} in []", :classic)
                when /[a-z0-9]/i
                  add(findings, protocol, "\\#{char} in []", :classic, :consumer)
                end
              end

              # Reports a POSIX class name glibc rejects: its GNU extensions and every negated
              # class. RE2/J and Ruby read all of them the same way
              #
              # @param posix [String] the class as written, e.g. `[:word:]`
              # @param protocol [Symbol] `:classic` or `:consumer`
              # @param findings [Array<Hash>] findings collector
              def check_posix_class(posix, protocol, findings)
                name = posix.delete("[]:")

                return unless name.start_with?("^") || %w[word ascii].include?(name)

                add(findings, protocol, posix, :classic)
              end

              # Reads what follows a `(?`
              #
              # @param scanner [StringScanner] scanner placed right after `(?`
              # @param protocol [Symbol] `:classic` or `:consumer`
              # @param findings [Array<Hash>] findings collector
              def check_group(scanner, protocol, findings)
                if (op = scanner.scan(/[=!]|<=|<!|>/))
                  # glibc and RE2/J both reject look-arounds and atomic groups
                  add(findings, protocol, "(?#{op}", :classic, :consumer)
                  return
                end

                if scanner.scan("#")
                  # glibc and RE2/J both reject a comment group. Consume it up to its closing
                  # `)` so its text is not scanned as pattern
                  add(findings, protocol, "(?#", :classic, :consumer, suggestion: "remove the comment")
                  scanner.scan(/(?:\\.|[^\\)])*\)/)
                  return
                end

                if (op = scanner.scan(/[~(]/))
                  # An empty match and a conditional group: glibc and RE2/J both reject them
                  add(findings, protocol, "(?#{op}", :classic, :consumer)
                  return
                end

                if scanner.scan("<")
                  # glibc rejects it and so does RE2/J before 1.8. Ruby rejects `(?P<`, so a
                  # source Ruby accepted can never carry it
                  add(findings, protocol, "(?<name>", :classic, :consumer, suggestion: "(...)")
                  return
                end

                if scanner.scan("'")
                  # A named group in the other Ruby spelling: glibc and RE2/J both reject it
                  add(findings, protocol, "(?'name'", :classic, :consumer, suggestion: "(...)")
                  return
                end

                flags = scanner.scan(/[a-zA-Z-]+/)
                scanner.scan(/[):]/)

                if flags
                  check_flags(flags, protocol, findings)
                else
                  add(findings, protocol, "(?:", :classic, suggestion: "(...)")
                end
              end

              # Reads the flags of an inline group
              #
              # @param flags [String] the flags as written, `-` included
              # @param protocol [Symbol] `:classic` or `:consumer`
              # @param findings [Array<Hash>] findings collector
              def check_flags(flags, protocol, findings)
                reported = "(?#{flags})"
                letters = flags.delete("-").chars
                # Only the enabled letters change what the group matches, the ones after the
                # `-` turn features off
                enabled = flags[/\A[a-zA-Z]*/].chars

                if flags == "-mix"
                  # Ruby writes it when one regexp is interpolated into another
                  add(
                    findings,
                    protocol,
                    reported,
                    :classic,
                    :consumer,
                    suggestion: "interpolate Regexp#source instead of the whole regexp"
                  )
                elsif (letters - CONSUMER_FLAGS).empty?
                  # RE2/J reads these flags the way Ruby does, glibc rejects the group
                  suggestion = "spell both cases, e.g. [Aa]" if enabled.include?("i")
                  add(findings, protocol, reported, :classic, suggestion: suggestion)
                elsif letters.include?("x")
                  # `/i` interpolated into another regexp arrives as `(?i-mx:...)`
                  if enabled.include?("i")
                    add(
                      findings,
                      protocol,
                      reported,
                      :classic,
                      :consumer,
                      suggestion: "spell both cases, e.g. [Aa]"
                    )
                  else
                    add(
                      findings,
                      protocol,
                      reported,
                      :classic,
                      :consumer,
                      suggestion: "remove the spaces and comments the flag adds"
                    )
                  end
                else
                  add(findings, protocol, reported, :classic, :consumer)
                end
              end

              # Reads a repetition operator and the lazy or possessive marker after it
              #
              # @param repeat [String] the operator as written
              # @param scanner [StringScanner] scanner placed right after the operator
              # @param protocol [Symbol] `:classic` or `:consumer`
              # @param findings [Array<Hash>] findings collector
              def check_repeat(repeat, scanner, protocol, findings)
                if repeat.start_with?("{,")
                  # RE2/J reads it as the text `{,n}`, glibc as `{0,n}`
                  add(
                    findings,
                    protocol,
                    repeat,
                    :consumer,
                    suggestion: repeat.sub("{,", "{0,")
                  )
                end

                mode = scanner.scan(/[?+]/)

                # A second repetition operator right after this one: RE2/J rejects the nesting.
                # glibc reads two plain operators in a row the way Ruby does. `{,n}` as the second
                # operator is text for RE2/J, so it nests nothing.
                # Look ahead without consuming: the operator is scanned on its own next
                if (stacked = scanner.check(/[*?+]/) || scanner.check(/\{\d+(?:,\d*)?\}/))
                  add(findings, protocol, "#{repeat}#{mode}#{stacked}", :consumer)

                  # The lazy `?` still makes the repetition optional for glibc, which shows unless
                  # the second operator allows none. There is no advice, because dropping the `?`
                  # can leave a possessive `++`
                  if mode == "?" && mandatory?(repeat) && !stacked.match?(/\A(?:[*?]|\{0)/)
                    add(findings, protocol, "#{repeat}?", :classic)
                  end

                  return
                end

                return unless mode

                if mode == "+"
                  # RE2/J has no possessive quantifiers and rejects them, except that it reads
                  # `{,n}` as text. glibc reads `?+` as `(x?)+`, which matches topics Ruby does
                  # not, so it is reported on classic too. The other possessive forms are not
                  # reported on classic
                  if repeat == "?"
                    add(findings, protocol, "?+", :classic, :consumer, suggestion: "?")
                  elsif repeat.start_with?("{")
                    # Ruby reads `x{n}+` as a repetition of a repetition, so the safe form
                    # keeps that shape instead of dropping the marker
                    safe = repeat.sub("{,", "{0,")
                    add(findings, protocol, "#{repeat}+", :consumer, suggestion: "(x#{safe})+")
                  else
                    add(findings, protocol, "#{repeat}+", :consumer, suggestion: repeat)
                  end

                  return
                end

                if (exact = repeat[/\A\{(\d+)\}\z/, 1])
                  # Ruby and glibc read `x{n}?` as optional, RE2/J as exactly n
                  if exact.to_i >= 1
                    add(
                      findings,
                      protocol,
                      "#{repeat}?",
                      :consumer,
                      suggestion: "(x#{repeat})?"
                    )
                  end
                elsif mandatory?(repeat)
                  # glibc has no lazy quantifiers: it reads the `?` as a quantifier of its own,
                  # which makes the repetition optional. It only matches other topics when the
                  # repetition required at least one, so `+?` and `{n,}?` and `{n,m}?` starting
                  # at 1 or more
                  add(findings, protocol, "#{repeat}?", :classic, suggestion: repeat)
                end
              end

              # Does a repetition operator require at least one repetition, so that a lazy `?`
              # after it changes what the pattern matches
              #
              # @param repeat [String] the operator as written
              # @return [Boolean] true for `+` and for `{n,}` and `{n,m}` starting at 1 or more
              def mandatory?(repeat)
                return true if repeat == "+"

                count = repeat[/\A\{(\d+),/, 1]

                !count.nil? && count.to_i >= 1
              end

              # Builds one finding
              #
              # @param reported [String] the syntax as the user wrote it
              # @param suggestion [String, nil] a safe form or an instruction, when one exists
              # @return [Hash] finding
              def finding(reported, suggestion)
                { syntax: reported, suggestion: suggestion }
              end

              # Adds a finding when the given protocol reads it differently
              #
              # @param findings [Array<Hash>] findings collector
              # @param protocol [Symbol] protocol of the checked subscription group
              # @param reported [String] the syntax as the user wrote it
              # @param protocols [Array<Symbol>] protocols that read it differently
              # @param suggestion [String, nil] a safe form, when the known one is not enough
              def add(findings, protocol, reported, *protocols, suggestion: nil)
                return unless protocols.include?(protocol)

                findings << finding(reported, suggestion || SUGGESTIONS[reported])
              end
            end
          end
        end
      end
    end
  end
end
