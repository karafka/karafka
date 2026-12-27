# frozen_string_literal: true

# Karafka Pro - Source Available Commercial Software
# Copyright (c) 2017-present Maciej Mensfeld. All rights reserved.
#
# This software is NOT open source. It is source-available commercial software
# requiring a paid license for use. It is NOT covered by LGPL.
#
# The author retains all right, title, and interest in this software,
# including all copyrights, patents, and other intellectual rights.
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
            # the precompiled `karafka-rdkafka` gems link glibc on a glibc host and musl on an
            # Alpine one, and librdkafka falls back to the engine bundled with it only on Windows
            # or on a build with `RDKAFKA_DISABLE_REGEX_EXT`. Under the `consumer` (KIP-848)
            # protocol librdkafka still compiles it with that libc first and refuses to subscribe
            # when the libc rejects it, and the broker then matches it with RE2/J. Where an engine
            # and Ruby disagree, a topic can match there and not in Ruby, and the subscription group
            # then resets on it in a loop, so the routing contract refuses such a pattern at boot.
            #
            # We report a construct when, for the protocol, an engine certainly matches other
            # topics than Ruby or rejects a subscription Ruby accepts. We stay silent where the
            # difference cannot add a topic: syntax inside a trailing run of atoms that can all
            # match nothing (the subscription has no end anchor), a lazy quantifier that only
            # makes a repetition optional where that adds no topic, and an option that changes
            # nothing for the source the engines get.
            #
            # The check is not complete: a rare construct an engine reads differently can stay
            # silent. The classic rows come from glibc and musl, the libcs of the Linux hosts
            # Karafka runs on; another libc can read more syntax differently than Ruby does.
            class SyntaxChecker
              # Escapes glibc reads the same way Ruby does outside of a bracket class
              CLASSIC_SAFE = %w[w W s S b B].freeze

              # Escapes musl reads the same way Ruby does outside of a bracket class. The other
              # classic rows hold on musl too, including every escape inside a bracket class.
              MUSL_SAFE = %w[d D x a e f n r t].freeze

              # Escapes RE2/J reads the same way Ruby does outside of a bracket class. The ones
              # with a rule of their own (`\d \D \A \z \Z \h \H \p \P`) are not listed here.
              CONSUMER_SAFE = %w[a f n r t v x 0].freeze

              # Escapes Ruby reads differently than the letters both libcs take there, while
              # RE2/J reads them the way Ruby does
              CLASS_SAFE_IN_CLASS = %w[a f n r t v 0 x d D w W s S].freeze

              # Escapes Ruby and both libcs read as the letter itself outside a bracket class
              CLASSIC_LETTER_SAFE = %w[E Q Y y q g k].freeze

              # Flags RE2/J accepts in an inline group. Ruby rejects `s` and `U`, so a source
              # Ruby accepted can never carry them
              CONSUMER_FLAGS = %w[i m].freeze

              # Property names RE2/J rejects while Ruby reads them as the class they name. RE2/J
              # reads the two-letter category codes and the script names the way Ruby does, so
              # those are not reported
              REJECTED_PROPERTIES = %w[
                ALNUM ALPHA BLANK CNTRL DIGIT GRAPH LOWER PRINT PUNCT SPACE UPPER XDIGIT
                WORD LETTER ASCII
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
                "\\h in []" => "0-9a-fA-F",
                "\\H in []" => "^0-9a-fA-F"
              }.freeze

              private_constant :CLASSIC_SAFE, :MUSL_SAFE, :CONSUMER_SAFE, :CLASS_SAFE_IN_CLASS,
                :CLASSIC_LETTER_SAFE, :CONSUMER_FLAGS, :REJECTED_PROPERTIES, :SUGGESTIONS

              # @param musl [Boolean] read the classic engine as the musl `regcomp`, which reads
              #   more escapes the way Ruby does. Defaults to true on a host whose libc is musl,
              #   because the precompiled gems link it there.
              def initialize(musl: RbConfig::CONFIG["host_os"].include?("musl"))
                @musl = musl
              end

              # Checks one pattern regexp for the given group protocol
              #
              # @param regexp [Regexp] regexp of the pattern as the user wrote it
              # @param protocol [Symbol] `:classic` for the classic protocol, `:consumer` for the
              #   `consumer` (KIP-848) one
              # @return [Array<Hash>] findings in the order they appear in the source, each with
              #   `:syntax` and `:suggestion`. `:suggestion` is `nil` when no safe form exists.
              def call(regexp, protocol)
                state = new_state(protocol)
                options = regexp.options
                extended = (options & Regexp::EXTENDED) == Regexp::EXTENDED
                ignorecase = (options & Regexp::IGNORECASE) == Regexp::IGNORECASE

                # The options never reach the engines: only the source does. With /x the source
                # holds whitespace and comments the engines do not skip, so the engine matches
                # other topics than Ruby. Without any, the source is what the engines get as is.
                if extended && extended_matters?(regexp.source)
                  reports = [finding("/x", "remove the spaces and comments the flag adds")]
                  # The source is not worth scanning: the engines already read its spaces
                  # differently. A letter anywhere still makes /i a difference of its own
                  reports << finding("/i", "spell both cases, e.g. [Aa]") if ignorecase &&
                    regexp.source.match?(/[a-zA-Z]/)

                  return reports.freeze
                end

                scan(regexp.source, protocol, state)
                settle(state)

                # /i changes nothing when no literal letter outside a bracket class, an escape
                # and the no-op tail stands in the source
                if ignorecase && state[:letters].any?
                  state[:findings].unshift(finding("/i", "spell both cases, e.g. [Aa]"))
                end

                state[:findings]
                  .map { |found| found.slice(:syntax, :suggestion) }
                  .uniq
                  .freeze
              end

              private

              # @param protocol [Symbol] `:classic` or `:consumer` the patterns of this topic
              #   will be evaluated with
              # @return [Hash] fresh scan state for one pattern and protocol
              def new_state(protocol)
                {
                  findings: [],
                  # Source position where the trailing run of atoms that can match nothing began,
                  # or nil when the last atom needed a character
                  tail: nil,
                  # Positions of the literal letters outside a bracket class and an escape
                  letters: [],
                  # Groups not closed yet, as [position, number of findings before the group]
                  open_groups: [],
                  # How many findings the earlier top-level branches left
                  settled: 0,
                  # How many capture groups the scan has opened so far
                  groups: 0,
                  # Did every atom so far match nothing at its place in some reading
                  prefix_empty: true,
                  # Where the last completed atom began
                  last_atom: 0,
                  # The last completed atom as [position, kind], waiting for a possible repeat. A
                  # group also carries the number of findings before it
                  atom: nil,
                  classic: protocol == :classic
                }
              end

              # Walks the source left to right and collects what an engine reads differently
              #
              # @param source [String] regexp source
              # @param protocol [Symbol] `:classic` or `:consumer`
              # @param state [Hash] scan state
              def scan(source, protocol, state)
                scanner = StringScanner.new(source)
                in_class = false
                # A `]` right after `[` or `[^` is a member of the class, not its end
                literal_close = false
                class_start = 0

                until scanner.eos?
                  pos = scanner.pos

                  # A doubled backslash is one literal backslash in every engine, so it must never
                  # let the character after it look like an escape
                  if scanner.scan("\\\\")
                    resolve_atom(state, nil)
                    literal_close = false
                    state[:atom] = [pos, :escape]
                    next
                  end

                  if scanner.scan("\\")
                    resolve_atom(state, nil)
                    literal_close = false
                    state[:atom] = [pos, check_escape(scanner, protocol, state, in_class, pos)]
                    next
                  end

                  if in_class
                    if scanner.scan("]")
                      unless literal_close
                        in_class = false
                        state[:atom] = [class_start, :class]
                      end
                      literal_close = false
                      next
                    end

                    literal_close = false

                    if (posix = scanner.scan(/\[:\^?[a-z]+:\]/))
                      check_posix_class(posix, protocol, state, class_start)
                      next
                    end

                    scanner.getch
                    next
                  end

                  if scanner.scan(/\[\^?/)
                    resolve_atom(state, nil)
                    in_class = true
                    literal_close = true
                    class_start = pos
                    next
                  end

                  if scanner.scan("(?")
                    resolve_atom(state, nil)
                    check_group(scanner, protocol, state, pos)
                    next
                  end

                  if scanner.scan("(")
                    resolve_atom(state, nil)
                    state[:groups] += 1
                    open_group(state, pos)
                    next
                  end

                  if scanner.scan(")")
                    # The atom inside the group completes here, so a lazy finding can tell
                    # whether something in the group still needs a character after it
                    resolve_atom(state, nil)
                    # Ruby accepts a `)` with no group we saw open, e.g. in `[[a])]` or `\c)`
                    start, before = state[:open_groups].pop || [pos, state[:findings].size]
                    state[:atom] = [start, :group, before]
                    next
                  end

                  if (repeat = scanner.scan(/\{(?:\d+,\d*|,\d+|\d+)\}/))
                    check_repeat(repeat, scanner, protocol, state, pos)
                    next
                  end

                  if (repeat = scanner.scan(/[*+?]/))
                    check_repeat(repeat, scanner, protocol, state, pos)
                    next
                  end

                  if scanner.scan("|")
                    resolve_atom(state, nil)

                    if state[:open_groups].empty?
                      # The branch before a top-level alternation ends here, so its own trailing
                      # run of atoms that can match nothing is settled
                      settle(state)
                      state[:tail] = nil
                      state[:settled] = state[:findings].size
                    end

                    next
                  end

                  # An anchor needs no character and keeps the subscription where it is
                  if scanner.scan(/[\^$]/)
                    resolve_atom(state, nil)
                    state[:atom] = [pos, :anchor]
                    next
                  end

                  char = scanner.getch
                  resolve_atom(state, nil)
                  state[:letters] << pos if char.match?(/[a-zA-Z]/)
                  state[:atom] = [pos, (char == ".") ? :dot : :char]
                end

                resolve_atom(state, nil)
              end

              # Settles the trailing run of atoms that can match nothing: the subscription has no
              # end anchor, so a difference inside that run matches the same topics on both
              # engines. Only the classic protocol gets the run, and only findings where an
              # engine still compiles the pattern: a rejected one breaks the subscription at any
              # position.
              #
              # @param state [Hash] scan state
              def settle(state)
                return unless state[:classic]

                tail = state[:tail]
                return unless tail

                drop_findings(state, state[:settled]) do |found|
                  !found[:rejected] && found[:pos] >= tail
                end

                letters = state[:letters]
                letters.pop while letters.any? && letters.last >= tail
              end

              # Remembers a group that opens here
              #
              # @param state [Hash] scan state
              # @param pos [Integer] source position of the `(`
              def open_group(state, pos)
                state[:open_groups].push([pos, state[:findings].size])
              end

              # Drops the matching findings of the current branch or group only. Going over all of
              # them for each branch or group is quadratic for a pattern built from a long list
              #
              # @param state [Hash] scan state
              # @param from [Integer] index of the first finding to look at
              # @yieldparam found [Hash] finding
              # @yieldreturn [Boolean] true to drop the finding
              def drop_findings(state, from, &)
                recent = state[:findings].slice!(from..)
                state[:findings].concat(recent.reject(&))
              end

              # Completes the atom that came before the current token or repeat: a mandatory one
              # ends the trailing run of atoms that can match nothing and needs a character, a
              # repeat that allows zero extends the run
              #
              # @param state [Hash] scan state
              # @param repeat [String, nil] the repeat operator that follows, if any
              def resolve_atom(state, repeat)
                atom = state[:atom]
                state[:atom] = nil
                return unless atom

                start, kind = atom
                state[:last_atom] = start
                state[:prefix_empty] = false unless kind == :anchor

                if repeat.nil?
                  # A group without a repeat can still match nothing on its own, so it neither
                  # ends nor starts the run
                  return if kind == :group

                  state[:tail] = nil
                  return
                end

                state[:tail] = if zero_allows?(repeat)
                  state[:tail] ? [state[:tail], start].min : start
                end
              end

              # Does a repeat operator allow its atom to match nothing
              #
              # @param repeat [String] the operator as written
              # @return [Boolean] true for `*`, `?` and `{0,n}`-shaped repeats
              def zero_allows?(repeat)
                return true if repeat == "*" || repeat == "?"
                return true if repeat.start_with?("{,")

                repeat.match?(/\A\{0(,\d*)?\}/)
              end

              # Does the source carry whitespace or a `#` outside a bracket class and an escape,
              # which /x makes Ruby skip but the engines match literally
              #
              # @param source [String] regexp source
              # @return [Boolean] true when /x changes what the engines match
              def extended_matters?(source)
                scanner = StringScanner.new(source)
                in_class = false
                literal_close = false

                until scanner.eos?
                  if scanner.scan(/\\[\s\S]/)
                    literal_close = false
                    next
                  end

                  if in_class
                    if scanner.scan("]")
                      in_class = false unless literal_close
                      literal_close = false
                      next
                    end

                    literal_close = false
                    scanner.getch
                    next
                  end

                  return true if scanner.scan(/[\s#]/)

                  if scanner.scan(/\[\^?/)
                    in_class = true
                    literal_close = true
                    next
                  end

                  scanner.getch
                end

                false
              end

              # Reads the escape after a backslash and reports what an engine reads differently
              #
              # @param scanner [StringScanner] scanner placed right after the backslash
              # @param protocol [Symbol] `:classic` or `:consumer`
              # @param state [Hash] scan state
              # @param in_class [Boolean] are we inside a bracket class
              # @param pos [Integer] source position of the backslash
              # @return [Symbol] what kind of atom the escape is in the Ruby reading
              def check_escape(scanner, protocol, state, in_class, pos)
                char = scanner.getch
                # A trailing backslash cannot come from a regexp Ruby accepted
                return :escape if char.nil?

                return check_class_escape(scanner, char, protocol, state, pos) if in_class

                case char
                when "d", "D"
                  # glibc compiles them as the letter itself, RE2/J as the class Ruby means.
                  # musl reads them the way Ruby does
                  add(state, protocol, "\\#{char}", :classic, pos: pos) unless @musl
                when "A"
                  # glibc reads it as the letter. Dropping it is not a safe form: the
                  # subscription is anchored with a leading `^`, so in `a|\Ab` the second
                  # branch would then match anywhere
                  add(state, protocol, "\\A", :classic, suggestion: "^", pos: pos)
                  return :anchor
                when "z"
                  add(state, protocol, "\\z", :classic, pos: pos)
                  return :anchor
                when "Z"
                  # glibc reads it as a letter, RE2/J rejects it
                  add(state, protocol, "\\Z", :classic, :consumer, pos: pos)
                  return :anchor
                when "h", "H"
                  # glibc reads them as letters, RE2/J rejects them
                  add(state, protocol, "\\#{char}", :classic, :consumer, pos: pos)
                when "p", "P"
                  check_property(scanner, char, protocol, state, pos)
                when "b", "B"
                  # glibc reads `\b` as a word boundary like Ruby; musl reads both as the
                  # letter itself
                  add(state, protocol, "\\#{char}", :classic, pos: pos) if @musl
                  return :anchor
                when *CLASSIC_SAFE
                  nil
                when /[1-9]/
                  if (octal = scan_octal(scanner, char))
                    # Ruby reads `\NN` as the octal escape. glibc has no octal escapes: it reads
                    # a multi-digit escape as a backreference and rejects it while the pattern
                    # has no group, and as the backreference plus the extra digits once it has
                    # one. musl reads the digits as themselves. RE2/J reads the octal escape
                    # the way Ruby does
                    add(
                      state,
                      protocol,
                      "\\#{octal}",
                      :classic,
                      rejected: !@musl && state[:groups].zero?,
                      pos: pos
                    )
                  elsif state[:groups] >= char.to_i
                    # A backreference: glibc reads it as Ruby does, RE2/J rejects it and musl
                    # reads it as the digit. Ruby rejects the escape until that many groups
                    # exist, so a source Ruby accepted can only carry it with enough of them
                    add(state, protocol, "\\#{char}", :classic, pos: pos) if @musl
                    add(state, protocol, "\\#{char}", :consumer, rejected: true, pos: pos)
                  end
                when /[a-z0-9]/i
                  unless CLASSIC_LETTER_SAFE.include?(char) || (@musl && MUSL_SAFE.include?(char))
                    add(state, protocol, "\\#{char}", :classic, pos: pos)
                  end

                  # RE2/J rejects every escape it does not know
                  add(state, protocol, "\\#{char}", :consumer, rejected: true, pos: pos) unless CONSUMER_SAFE.include?(char)
                end

                :escape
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
              # glibc has no property escapes: outside a bracket class it rejects them, inside it
              # reads the letters. RE2/J rejects some because of the name, so inside a bracket class
              # the consumer report has the name
              #
              # @param scanner [StringScanner] scanner placed right after the `\p` or `\P`
              # @param char [String] `p` or `P`
              # @param protocol [Symbol] `:classic` or `:consumer`
              # @param state [Hash] scan state
              # @param pos [Integer] source position of the backslash
              # @param place [String] what the report says about the place of the escape
              def check_property(scanner, char, protocol, state, pos, place = "")
                add(
                  state,
                  protocol,
                  "\\#{char}#{place}",
                  :classic,
                  rejected: place.empty?,
                  pos: pos
                )

                # Outside a bracket class the libc rejects every name, on both protocols
                return if place.empty?
                return unless (body = scanner.check(/\{\^?[a-zA-Z]+\}/))

                name = body.delete("{}^")

                # RE2/J reads the two-letter category codes and the script names the way Ruby
                # does. It rejects every other name Ruby accepts, and every name that does not
                # start with a capital letter
                return unless REJECTED_PROPERTIES.include?(name.upcase) || name.match?(/\A[a-z]/)

                add(state, protocol, "\\#{char}#{body}#{place}", :consumer, rejected: true, pos: pos)
              end

              # Reads an escape inside a bracket class
              #
              # glibc takes every backslash there as a literal backslash, so only an escape that
              # just adds a backslash to the set is safe: no topic name holds a backslash.
              #
              # @param scanner [StringScanner] scanner placed right after the backslash
              # @param char [String] escaped character
              # @param protocol [Symbol] `:classic` or `:consumer`
              # @param state [Hash] scan state
              # @param pos [Integer] source position of the backslash
              def check_class_escape(scanner, char, protocol, state, pos)
                case char
                when "-"
                  # Only a `-` before the closing `]` stays a plain dash for glibc, anywhere else
                  # it opens a range starting at the backslash
                  return if scanner.match?(/\]/)

                  add(
                    state,
                    protocol,
                    "\\- in []",
                    :classic,
                    suggestion: "put - last in the class",
                    pos: pos
                  )
                when "p", "P"
                  check_property(scanner, char, protocol, state, pos, " in []")
                when "h", "H", "b"
                  # Ruby reads `\h \H` as hex classes and `\b` as a backspace there, glibc as
                  # the letter, and RE2/J rejects all three
                  add(state, protocol, "\\#{char} in []", :classic, pos: pos)
                  add(state, protocol, "\\#{char} in []", :consumer, rejected: true, pos: pos)
                when /[1-7]/
                  # Ruby reads the octal escapes and the single digits as control characters
                  # and both libcs read the digits as themselves. RE2/J reads a multi-digit
                  # octal the way Ruby does and rejects a single digit
                  octal = scan_octal(scanner, char)

                  if octal
                    add(state, protocol, "\\#{octal} in []", :classic, pos: pos)
                  else
                    add(state, protocol, "\\#{char} in []", :classic, pos: pos)
                    add(state, protocol, "\\#{char} in []", :consumer, rejected: true, pos: pos)
                  end
                when "0"
                  # Ruby and RE2/J read `\0` as NUL and both libcs as the digit
                  add(state, protocol, "\\0 in []", :classic, pos: pos)
                when "e"
                  # Ruby reads the escape as the control character and both libcs as the letter
                  add(state, protocol, "\\e in []", :classic, pos: pos)
                  add(state, protocol, "\\e in []", :consumer, rejected: true, pos: pos)
                when *CLASS_SAFE_IN_CLASS
                  # Ruby reads these differently than the letter both libcs take there, while
                  # RE2/J reads them the way Ruby does
                  add(state, protocol, "\\#{char} in []", :classic, pos: pos)
                when /[a-z0-9]/i
                  # Ruby reads the other escapes as the letter itself and both libcs agree;
                  # RE2/J rejects them
                  add(state, protocol, "\\#{char} in []", :consumer, rejected: true, pos: pos)
                end
              end

              # Reports a POSIX class name glibc rejects: its GNU extensions and every negated
              # class. RE2/J and Ruby read all of them the same way
              #
              # @param posix [String] the class as written, e.g. `[:word:]`
              # @param protocol [Symbol] `:classic` or `:consumer`
              # @param state [Hash] scan state
              # @param pos [Integer] source position of the opening `[`
              def check_posix_class(posix, protocol, state, pos)
                name = posix.delete("[]:")

                return unless name.start_with?("^") || %w[word ascii].include?(name)

                add(state, protocol, posix, :classic, rejected: true, pos: pos)
              end

              # Reads what follows a `(?`
              #
              # @param scanner [StringScanner] scanner placed right after `(?`
              # @param protocol [Symbol] `:classic` or `:consumer`
              # @param state [Hash] scan state
              # @param pos [Integer] source position of the `(`
              def check_group(scanner, protocol, state, pos)
                open_group(state, pos)

                if (op = scanner.scan(/[=!]|<=|<!|>/))
                  # glibc and RE2/J both reject look-arounds and atomic groups
                  add(state, protocol, "(?#{op}", :classic, :consumer, rejected: true, pos: pos)
                  return
                end

                if scanner.scan("#")
                  # glibc and RE2/J both reject a comment group. Consume it up to its closing
                  # `)` so its text is not scanned as pattern
                  add(
                    state,
                    protocol,
                    "(?#",
                    :classic,
                    :consumer,
                    rejected: true,
                    suggestion: "remove the comment",
                    pos: pos
                  )
                  scanner.scan(/(?:\\.|[^\\)])*\)/)
                  state[:open_groups].pop
                  return
                end

                if (op = scanner.scan(/[~(]/))
                  # An empty match and a conditional group: glibc and RE2/J both reject them
                  add(state, protocol, "(?#{op}", :classic, :consumer, rejected: true, pos: pos)
                  # The condition has a `)` of its own, which does not close the group
                  scanner.scan(/[^)]*\)/) if op == "("
                  return
                end

                if scanner.scan("<")
                  # glibc rejects it and so does RE2/J before 1.8, while librdkafka compiles
                  # every subscription with the libc of the host before it sends it, on both
                  # protocols
                  add(
                    state,
                    protocol,
                    "(?<name>",
                    :classic,
                    :consumer,
                    rejected: true,
                    suggestion: "(...)",
                    pos: pos
                  )
                  return
                end

                if scanner.scan("'")
                  # A named group in the other Ruby spelling: glibc and RE2/J both reject it
                  add(
                    state,
                    protocol,
                    "(?'name'",
                    :classic,
                    :consumer,
                    rejected: true,
                    suggestion: "(...)",
                    pos: pos
                  )
                  return
                end

                flags = scanner.scan(/[a-zA-Z-]+/)
                # `(?i)` only sets the flags and leaves no group open
                state[:open_groups].pop if scanner.scan(/[):]/) == ")"

                if flags
                  check_flags(flags, protocol, state, pos)
                else
                  add(state, protocol, "(?:", :classic, rejected: true, suggestion: "(...)", pos: pos)
                end
              end

              # Reads the flags of an inline group
              #
              # @param flags [String] the flags as written, `-` included
              # @param protocol [Symbol] `:classic` or `:consumer`
              # @param state [Hash] scan state
              # @param pos [Integer] source position of the `(`
              def check_flags(flags, protocol, state, pos)
                reported = "(?#{flags})"
                letters = flags.delete("-").chars
                # Only the enabled letters change what the group matches, the ones after the
                # `-` turn features off
                enabled = flags[/\A[a-zA-Z]*/].chars

                if flags == "-mix"
                  # Ruby writes it when one regexp is interpolated into another
                  add(
                    state,
                    protocol,
                    reported,
                    :classic,
                    :consumer,
                    rejected: true,
                    suggestion: "interpolate Regexp#source instead of the whole regexp",
                    pos: pos
                  )
                elsif (letters - CONSUMER_FLAGS).empty?
                  # RE2/J reads these flags the way Ruby does, glibc rejects the group
                  suggestion = "spell both cases, e.g. [Aa]" if enabled.include?("i")
                  add(state, protocol, reported, :classic, rejected: true, suggestion: suggestion, pos: pos)
                elsif letters.include?("x")
                  # `/i` interpolated into another regexp arrives as `(?i-mx:...)`
                  if enabled.include?("i")
                    add(
                      state,
                      protocol,
                      reported,
                      :classic,
                      :consumer,
                      rejected: true,
                      suggestion: "spell both cases, e.g. [Aa]",
                      pos: pos
                    )
                  else
                    add(
                      state,
                      protocol,
                      reported,
                      :classic,
                      :consumer,
                      rejected: true,
                      suggestion: "remove the spaces and comments the flag adds",
                      pos: pos
                    )
                  end
                else
                  add(state, protocol, reported, :classic, :consumer, rejected: true, pos: pos)
                end
              end

              # Reads a repetition operator and the lazy or possessive marker after it
              #
              # @param repeat [String] the operator as written
              # @param scanner [StringScanner] scanner placed right after the operator
              # @param protocol [Symbol] `:classic` or `:consumer`
              # @param state [Hash] scan state
              # @param pos [Integer] source position of the operator
              def check_repeat(repeat, scanner, protocol, state, pos)
                if repeat.start_with?("{,")
                  # RE2/J reads it as the text `{,n}`, glibc as `{0,n}` and musl rejects it
                  add(
                    state,
                    protocol,
                    repeat,
                    :consumer,
                    suggestion: repeat.sub("{,", "{0,"),
                    pos: pos
                  )
                  if @musl
                    add(
                      state,
                      protocol,
                      repeat,
                      :classic,
                      rejected: true,
                      suggestion: repeat.sub("{,", "{0,"),
                      pos: pos
                    )
                  end
                elsif (limits = repeat.match(/\A\{(\d+)(?:,(\d*))?\}/)) &&
                    [limits[1], limits[2]].compact.any? { |n| n.length > 1 && n.start_with?("0") }
                  # A limit with a leading zero: Ruby and both libcs read it as the repeat it
                  # spells, RE2/J reads the whole operator as text
                  clean = "{#{limits[1].to_i}"
                  clean += ",#{limits[2].to_i}" if limits[2]

                  add(
                    state,
                    protocol,
                    repeat,
                    :consumer,
                    suggestion: "#{clean}}",
                    pos: pos
                  )
                end

                mode = scanner.scan(/[?+]/)

                # A second repetition operator right after this one: RE2/J rejects the nesting.
                # glibc reads two plain operators in a row the way Ruby does. `{,n}` as the second
                # operator is text for RE2/J, so it nests nothing.
                # Look ahead without consuming: the operator is scanned on its own next
                stacked = scanner.check(/[*?+]/) || scanner.check(/\{\d+(?:,\d*)?\}/)

                if stacked
                  add(
                    state,
                    protocol,
                    "#{repeat}#{mode}#{stacked}",
                    :consumer,
                    rejected: true,
                    pos: pos
                  )
                end

                # A `{,n}` right after the lazy `?` is text for glibc, and text no topic name
                # can hold, so the optional repetition adds no topic
                text_tail = mode == "?" && !stacked && scanner.check(/\{,\d+\}/)

                atom = state[:atom]
                prefix_empty = state[:prefix_empty]

                # A repeat of a group that allows zero hides the difference of a lazy quantifier
                # inside it, as long as nothing in the group needs a character after it
                if atom && atom[1] == :group && zero_allows?(repeat)
                  drop_findings(state, atom[2]) do |found|
                    found[:lazy] && found[:pos] >= atom[0] && found[:pos] >= state[:last_atom]
                  end
                end

                resolve_atom(state, repeat)

                return unless mode

                if mode == "+"
                  # RE2/J has no possessive quantifiers and rejects them, except that it reads
                  # `{,n}` as text. glibc reads a possessive marker as a plain repeat of the
                  # same atom, which matches the same topics, so it is not reported there
                  if repeat == "?"
                    add(
                      state,
                      protocol,
                      "?+",
                      :consumer,
                      rejected: true,
                      suggestion: "?",
                      pos: pos
                    )
                  elsif repeat.start_with?("{")
                    # Ruby reads `x{n}+` as a repetition of a repetition, so the safe form
                    # keeps that shape instead of dropping the marker
                    safe = repeat.sub("{,", "{0,")
                    add(
                      state,
                      protocol,
                      "#{repeat}+",
                      :consumer,
                      rejected: true,
                      suggestion: "(x#{safe})+",
                      pos: pos
                    )
                  else
                    add(
                      state,
                      protocol,
                      "#{repeat}+",
                      :consumer,
                      rejected: true,
                      suggestion: repeat,
                      pos: pos
                    )
                  end

                  return
                end

                if (exact = repeat[/\A\{(\d+)\}\z/, 1])
                  # Ruby and glibc read `x{n}?` as optional, RE2/J as exactly n
                  if exact.to_i >= 1
                    add(
                      state,
                      protocol,
                      "#{repeat}?",
                      :consumer,
                      suggestion: "(x#{repeat})?",
                      pos: pos
                    )
                  end
                elsif mandatory?(repeat) && !text_tail && !(stacked && zero_allows?(stacked)) &&
                    !hidden_lazy?(atom, prefix_empty, scanner)
                  # Neither libc has lazy quantifiers: both read the `?` as a quantifier of its
                  # own, which makes the repetition optional. That matches other topics because
                  # the subscription has no end anchor. A stacked repeat that requires a
                  # character keeps the difference but leaves no simple safe form, and one that
                  # allows none absorbs it
                  add(
                    state,
                    protocol,
                    "#{repeat}?",
                    :classic,
                    suggestion: stacked ? nil : repeat,
                    lazy: true,
                    pos: pos
                  )
                end
              end

              # Can the difference of a lazy quantifier match no extra topic: its atom needs a
              # character that every topic name already has at that place, or the source ends
              # with the end anchor right after it while nothing before it needs a character
              #
              # @param atom [Array, nil] the repeated atom as [position, kind]
              # @param prefix_empty [Boolean] did nothing before the atom need a character
              # @param scanner [StringScanner] scanner placed right after the lazy `?`
              # @return [Boolean] true when the classic engines read it like Ruby
              def hidden_lazy?(atom, prefix_empty, scanner)
                return false unless atom
                return false unless prefix_empty

                rest = scanner.rest

                return true if rest.empty? && atom[1] == :dot
                return true if rest == "$"

                false
              end

              # Does a repetition operator require at least one repetition, so that a lazy `?`
              # after it changes what the pattern matches
              #
              # @param repeat [String] the operator as written
              # @return [Boolean] true for `+` and for `{n,}` and `{n,m}` starting at 1 or more
              def mandatory?(repeat)
                return true if repeat == "+"

                count = repeat[/\A\{(\d+)(?:,\d*)?\}/, 1]

                !count.nil? && count.to_i >= 1
              end

              # Builds one finding that no scan rule produces
              #
              # @param reported [String] the syntax as the user wrote it
              # @param suggestion [String] a safe form or an instruction
              # @return [Hash] finding
              def finding(reported, suggestion)
                { syntax: reported, suggestion: suggestion, pos: -1, rejected: true, lazy: false }
              end

              # Adds a finding when the given protocol reads it differently
              #
              # @param state [Hash] scan state
              # @param protocol [Symbol] protocol of the checked subscription group
              # @param reported [String] the syntax as the user wrote it
              # @param protocols [Array<Symbol>] protocols that read it differently
              # @param suggestion [String, nil] a safe form, when the known one is not enough
              # @param rejected [Boolean] do the engines reject the pattern, so no position in it
              #   can hide the difference
              # @param lazy [Boolean] is this a lazy quantifier, which a repeat of the atom's own
              #   group can hide
              # @param pos [Integer] source position the finding was found at
              def add(state, protocol, reported, *protocols, pos:, suggestion: nil, rejected: false,
                lazy: false)
                # librdkafka compiles every subscription with the libc of the host before it sends
                # it, also under the `consumer` protocol, so what the libc rejects fails on both
                return unless protocols.include?(protocol) || (rejected && protocols.include?(:classic))

                state[:findings] << {
                  syntax: reported,
                  suggestion: suggestion || SUGGESTIONS[reported],
                  pos: pos,
                  rejected: rejected,
                  lazy: lazy
                }
              end
            end
          end
        end
      end
    end
  end
end
