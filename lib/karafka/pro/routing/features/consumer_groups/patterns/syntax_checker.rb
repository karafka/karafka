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
            # difference cannot add a topic, for example in `foo-\d*`: the subscription has no end
            # anchor, so `foo-` alone already matches. That depends on the groups and branches
            # around the construct, so we read the source into a tree and decide on it.
            #
            # The check is not complete: a rare construct an engine reads differently can stay
            # silent. The classic rows come from glibc and musl, the libcs of the Linux hosts
            # Karafka runs on; another libc can read more syntax differently than Ruby does.
            class SyntaxChecker
              # Escapes both libcs read the same way Ruby does outside of a bracket class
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
                "\\h in []" => "0-9a-fA-F"
              }.freeze

              # One atom of the source with its repeat. `from` and `to` delimit its findings, those
              # of everything inside it included
              Item = Struct.new(
                :kind, :start, :stop, :from, :to, :min, :max, :possessive, :repeat_finding, :branches,
                # Can it match nothing
                :nullable,
                # Can one repetition of it match any single character
                :any,
                # Does it match any run of characters, so an optional neighbour adds nothing to it
                :absorber
              )

              # One alternative of a group or of the whole source
              Branch = Struct.new(
                :start, :stop, :from, :to, :items,
                # Can it match nothing
                :nullable,
                # Can it match any single character
                :any,
                # Does it match any run of characters
                :absorber,
                # Does it match every topic when nothing else has to follow
                :universal
              )

              # What surrounds the branches of a group
              #
              # - `tail`: can everything after them match nothing, up to the end of the source
              # - `only_end`: do only end anchors follow, at least one
              # - `anchored`: does only the start anchor stand before them
              # - `free`: is a branch that matches nothing no news, because the group can be skipped
              # - `loop`: does the group repeat with no upper limit and hold nothing else
              Context = Struct.new(:tail, :only_end, :anchored, :free, :loop)

              private_constant :Item, :Branch, :Context, :CLASSIC_SAFE, :MUSL_SAFE,
                :CONSUMER_SAFE, :CLASS_SAFE_IN_CLASS, :CLASSIC_LETTER_SAFE, :CONSUMER_FLAGS, :REJECTED_PROPERTIES, :SUGGESTIONS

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

                state = { findings: [], groups: 0 }
                root = scan(regexp.source, protocol, state, ignorecase)
                drop_harmless(root, regexp.source, state[:findings]) if protocol == :classic

                # /i changes nothing when no literal letter outside a bracket class and an escape
                # is left
                letters, findings = state[:findings].partition { |found| found[:letter] }
                findings.unshift(finding("/i", "spell both cases, e.g. [Aa]")) if letters.any?

                findings
                  .map { |found| found.slice(:syntax, :suggestion) }
                  .uniq
                  .freeze
              end

              private

              # Reads the source left to right into a tree and collects what an engine reads
              # differently
              #
              # @param source [String] regexp source
              # @param protocol [Symbol] `:classic` or `:consumer`
              # @param state [Hash] scan state
              # @param ignorecase [Boolean] should the literal letters be marked
              # @return [Array<Branch>] top-level branches
              def scan(source, protocol, state, ignorecase)
                scanner = StringScanner.new(source)
                findings = state[:findings]
                root = [new_branch(0, findings)]
                branches = root
                # The groups not closed yet, each with the branches it stands in
                open_groups = []

                until scanner.eos?
                  pos = scanner.pos
                  from = findings.size
                  items = branches.last.items

                  # Plain text at once, without its last character when that one repeats
                  if scanner.scan(/[^\\\[()*+?{|^$.]+(?![*+?{])/) ||
                      scanner.scan(/[^\\\[()*+?{|^$.]/)
                    findings << { letter: true } if ignorecase && scanner.matched.match?(/[a-zA-Z]/)
                    items << new_item(:text, pos, scanner, from, findings)
                  elsif scanner.scan("\\")
                    kind = check_escape(scanner, protocol, state, false)
                    items << new_item(kind, pos, scanner, from, findings)
                  elsif scanner.scan(/\[\^?/)
                    scan_class(scanner, protocol, state)
                    items << new_item(:class, pos, scanner, from, findings)
                  elsif scanner.scan("(")
                    if scanner.scan("?")
                      next unless check_group(scanner, protocol, state)
                    else
                      state[:groups] += 1
                    end

                    group = new_item(:group, pos, scanner, from, findings)
                    items << group
                    open_groups << [group, branches]
                    branches = group.branches = [new_branch(scanner.pos, findings)]
                  elsif open_groups.any? && scanner.scan(")")
                    close_branch(branches.last, pos, findings)
                    group, branches = open_groups.pop
                    close_group(group, scanner.pos, findings)
                  elsif (repeat = scanner.scan(/\{(?:\d+,\d*|,\d+|\d+)\}|[*+?]/))
                    check_repeat(items, repeat, scanner, protocol, state)
                  elsif scanner.scan("|")
                    close_branch(branches.last, pos, findings)
                    branches << new_branch(scanner.pos, findings)
                  elsif (anchor = scanner.scan(/[\^$]/))
                    kind = (anchor == "$") ? :end_anchor : :start_anchor
                    items << new_item(kind, pos, scanner, from, findings)
                  elsif scanner.scan(".")
                    items << new_item(:dot, pos, scanner, from, findings)
                  else
                    # A `{` that opens no repeat, or a `)` with no group we saw open: Ruby nests
                    # bracket classes, as in `[[a])]`, and we do not
                    scanner.getch
                    items << new_item(:text, pos, scanner, from, findings)
                  end
                end

                close_branch(branches.last, scanner.pos, findings)

                # A `(` that only looks like a group to us, as in `\c(`, has no `)`
                open_groups.reverse_each do |group, outer|
                  close_group(group, scanner.pos, findings)
                  close_branch(outer.last, scanner.pos, findings)
                end

                root
              end

              # Reads a bracket class up to its closing `]`
              #
              # @param scanner [StringScanner] scanner placed right after the `[` or `[^`
              # @param protocol [Symbol] `:classic` or `:consumer`
              # @param state [Hash] scan state
              def scan_class(scanner, protocol, state)
                # A `]` right after `[` or `[^` is a member of the class, not its end
                scanner.scan("]")

                until scanner.eos? || scanner.scan("]")
                  if scanner.scan("\\")
                    check_escape(scanner, protocol, state, true)
                  elsif (posix = scanner.scan(/\[:\^?[a-z]+:\]/))
                    check_posix_class(posix, protocol, state)
                  else
                    scanner.getch
                  end
                end
              end

              # @param kind [Symbol] kind of the atom
              # @param start [Integer] source position it starts at
              # @param scanner [StringScanner] scanner placed right after it
              # @param from [Integer] number of findings before it
              # @param findings [Array<Hash>] findings so far
              # @return [Item] item with no repeat
              def new_item(kind, start, scanner, from, findings)
                Item.new(
                  kind, start, scanner.pos, from, findings.size, 1, 1, false, nil, nil, false, kind == :dot, false
                )
              end

              # @param start [Integer] source position it starts at
              # @param findings [Array<Hash>] findings so far
              # @return [Branch] branch with no items
              def new_branch(start, findings)
                Branch.new(start, nil, findings.size, nil, [])
              end

              # @param branch [Branch] branch that ends here
              # @param stop [Integer] source position it ends at
              # @param findings [Array<Hash>] findings so far
              def close_branch(branch, stop, findings)
                items = branch.items
                branch.stop = stop
                branch.to = findings.size
                branch.nullable = items.all?(&:nullable)

                # A possessive item gives nothing back, so what follows it can fail because of it
                needed = items.reject { |item| item.nullable && !item.possessive }
                candidates = needed.empty? ? items : needed
                branch.any = needed.size <= 1 && candidates.any? { |item| one_of_any?(item) }
                branch.absorber = needed.size <= 1 && candidates.any?(&:absorber)

                needed.shift if items.first&.kind == :start_anchor
                ended = items.last&.kind == :end_anchor && needed.pop
                candidates = items if needed.empty?

                # An end anchor leaves the topic to one item that has to match any run
                branch.universal = branch.nullable || (needed.empty? && !ended) ||
                  (needed.size <= 1 && candidates.any? { |item| one_of_any?(item) && (!ended || item.absorber) })
              end

              # @param item [Item] item with its repeat already read
              # @return [Boolean] can the item match any single character
              def one_of_any?(item)
                item.any && item.min <= 1 && item.max != 0
              end

              # @param group [Item] group that ends here, with all its branches closed
              # @param stop [Integer] source position it ends at
              # @param findings [Array<Hash>] findings so far
              def close_group(group, stop, findings)
                group.stop = stop
                group.to = findings.size
                group.nullable = group.branches.any?(&:nullable)
                group.any = group.branches.any?(&:any)
                group.absorber = group.branches.any?(&:absorber)
              end

              # Gives the item the next repeat applies to. Ruby repeats a repeat as if it stood in
              # a group, so an item that already has one gets a group around it
              #
              # @param items [Array<Item>] items of the current branch
              # @param findings [Array<Hash>] findings so far
              # @return [Item, nil] item to repeat, nil when nothing stands before the repeat
              def repeated_item(items, findings)
                item = items.last
                return item if item.nil? || (item.min == 1 && item.max == 1)

                branch = Branch.new(item.start, nil, item.from, nil, [item])
                close_branch(branch, item.stop, findings)

                group = item.dup
                group.kind = :group
                group.branches = [branch]
                group.min = group.max = 1
                group.possessive = false
                group.repeat_finding = nil
                close_group(group, item.stop, findings)

                items[-1] = group
              end

              # Drops the findings that add no topic on the classic protocol
              #
              # @param root [Array<Branch>] top-level branches
              # @param source [String] regexp source
              # @param findings [Array<Hash>] findings of the whole source
              def drop_harmless(root, source, findings)
                return if findings.empty?

                # Such a branch makes the subscription match every topic, on the libc and in Ruby
                if root.any?(&:universal)
                  mark_harmless(findings, 0, findings.size)
                else
                  # Only the first branch gets the `^` the subscription starts with
                  first, *others = root
                  mark_longer_branches(root, others, source, findings)

                  # A list and not a recursion: Ruby accepts thousands of nested groups
                  pending = [[first, Context.new(true, false, true, false, false)]]
                  others.each do |branch|
                    pending << [branch, Context.new(true, false, false, false, false)]
                  end

                  while (branch, context = pending.pop)
                    check_branch(branch, context, source, findings, pending) if branch.to > branch.from
                  end
                end

                findings.reject! { |found| found[:harmless] && !found[:rejected] }
              end

              # Looks at every item of a branch with findings and adds the groups that need a look
              # inside to the list
              #
              # @param branch [Branch] branch with at least one finding
              # @param context [Context] what surrounds it
              # @param source [String] regexp source
              # @param findings [Array<Hash>] findings of the whole source
              # @param pending [Array<Array>] branches still to check, with their contexts
              def check_branch(branch, context, source, findings, pending)
                items = branch.items
                alone = items.one?
                contexts = item_contexts(items, context)
                covered = covered_items(items)

                items.each_with_index do |item, index|
                  next if item.to == item.from

                  around = contexts[index]

                  # Without the item the same topics match, so what is inside it cannot matter
                  if item.nullable && (around.tail || covered[index])
                    mark_harmless(findings, item.from, item.to)
                    next
                  end

                  if item.repeat_finding && harmless_repeat?(item, around, alone)
                    mark_harmless(findings, item.repeat_finding, item.repeat_finding + 1)
                  end

                  next unless item.branches

                  inner = inner_context(item, around, alone)
                  mark_longer_branches(item.branches, item.branches, source, findings) if inner.tail
                  item.branches.each { |inside| pending << [inside, inner] }
                end
              end

              # @param items [Array<Item>] items of one branch
              # @param context [Context] what surrounds the branch
              # @return [Array<Context>] what surrounds each item
              def item_contexts(items, context)
                contexts = Array.new(items.size) { context.dup }

                contexts.each_with_index do |around, index|
                  next if index.zero?

                  around.anchored = items[index - 1].kind == :start_anchor
                end

                (items.size - 2).downto(0) do |index|
                  after = items[index + 1]
                  contexts[index].tail = contexts[index + 1].tail && after.nullable
                  contexts[index].only_end = after.kind == :end_anchor
                end

                contexts
              end

              # Finds the items that stand next to one that matches any run of characters, with
              # nothing mandatory between them: `.*` matches what the `\d*` of `.*\d*x` does
              #
              # @param items [Array<Item>] items of one branch
              # @return [Array<Boolean>] is each item covered by such a neighbour
              def covered_items(items)
                covered = Array.new(items.size, false)

                [items.each_index, items.each_index.reverse_each].each do |indexes|
                  absorbing = false

                  indexes.each do |index|
                    item = items[index]
                    covered[index] ||= absorbing && !item.possessive
                    absorbing = item.absorber || (absorbing && item.nullable)
                  end
                end

                covered
              end

              # @param group [Item] group
              # @param around [Context] what surrounds it
              # @param alone [Boolean] is it the only item of its branch
              # @return [Context] what surrounds the branches of the group
              def inner_context(group, around, alone)
                # With two or more mandatory repetitions another one can follow each branch
                once = group.min <= 1

                Context.new(
                  once && around.tail,
                  once && around.only_end,
                  around.anchored,
                  group.nullable || (once && alone && around.free),
                  group.max.nil? || (alone && around.loop)
                )
              end

              # Does a lazy or possessive repeat match the same topics on both libcs as in Ruby
              #
              # @param item [Item] item with the repeat
              # @param around [Context] what surrounds it
              # @param alone [Boolean] is it the only item of its branch
              # @return [Boolean] true when the difference adds no topic
              def harmless_repeat?(item, around, alone)
                branches = item.branches

                # The libcs repeat what Ruby reads as `?+`. That is no news when it repeats anyway
                if item.possessive
                  return true if alone && around.loop

                  inside = branches.first.items if branches&.one?
                  return !inside.nil? && inside.one? && inside.first.max.nil?
                end

                # The libcs also skip what Ruby reads as a lazy `+?`. That is no news when it can
                # match nothing anyway, or when its group can be skipped with it
                return true if branches&.any?(&:nullable)
                return true if alone && around.free
                # No topic name is empty, so skipping the whole source adds none
                around.anchored && around.only_end
              end

              # Marks what follows the text of a shorter branch, when nothing has to follow the
              # branches: `foo` already matches every topic that `foo\d+` does
              #
              # @param branches [Array<Branch>] branches to look at
              # @param shorter [Array<Branch>] branches that may match on their own
              # @param source [String] regexp source
              # @param findings [Array<Hash>] findings of the whole source
              def mark_longer_branches(branches, shorter, source, findings)
                return if branches.one?

                texts = Set.new(shorter) { |branch| source.byteslice(branch.start...branch.stop) }
                sizes = texts.map(&:bytesize).uniq.sort

                branches.each do |branch|
                  next if branch.to == branch.from

                  sizes.each do |size|
                    stop = branch.start + size
                    break if stop >= branch.stop
                    next unless texts.include?(source.byteslice(branch.start, size))

                    # The shorter text must not end inside an item: `foo` is no start of `foo*`
                    index = branch.items.index { |item| item.stop > stop }
                    item = branch.items[index]
                    next if item.start < stop && (item.kind != :text || item.max != 1)

                    mark_harmless(findings, (item.start < stop) ? item.to : item.from, branch.to)
                    break
                  end
                end
              end

              # @param findings [Array<Hash>] findings of the whole source
              # @param from [Integer] index of the first one to mark
              # @param to [Integer] index after the last one to mark
              def mark_harmless(findings, from, to)
                (from...to).each { |index| findings[index][:harmless] = true }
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
              # @return [Symbol] what kind of atom the escape is in the Ruby reading
              def check_escape(scanner, protocol, state, in_class)
                char = scanner.getch
                # A trailing backslash cannot come from a regexp Ruby accepted
                return :escape if char.nil?

                return check_class_escape(scanner, char, protocol, state) if in_class

                case char
                when "d", "D"
                  # glibc compiles them as the letter itself, RE2/J as the class Ruby means.
                  # musl reads them the way Ruby does
                  add(state, protocol, "\\#{char}", :classic) unless @musl
                when "A"
                  # glibc reads it as the letter. Dropping it is not a safe form: the
                  # subscription is anchored with a leading `^`, so in `a|\Ab` the second
                  # branch would then match anywhere
                  add(state, protocol, "\\A", :classic, suggestion: "^")
                  return :anchor
                when "z"
                  add(state, protocol, "\\z", :classic)
                  return :anchor
                when "Z"
                  # glibc reads it as a letter, RE2/J rejects it
                  add(state, protocol, "\\Z", :classic, :consumer)
                  return :anchor
                when "h", "H"
                  # glibc reads them as letters, RE2/J rejects them
                  add(state, protocol, "\\#{char}", :classic, :consumer)
                when "p", "P"
                  check_property(scanner, char, protocol, state)
                when "b", "B"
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
                      rejected: !@musl && state[:groups].zero?
                    )
                  elsif state[:groups] >= char.to_i
                    # A backreference: glibc reads it as Ruby does, RE2/J rejects it and musl
                    # reads it as the digit. Ruby rejects the escape until that many groups
                    # exist, so a source Ruby accepted can only carry it with enough of them
                    add(state, protocol, "\\#{char}", :classic) if @musl
                    add(state, protocol, "\\#{char}", :consumer, rejected: true)
                  end
                when /[a-z0-9]/i
                  unless CLASSIC_LETTER_SAFE.include?(char) || (@musl && MUSL_SAFE.include?(char))
                    add(state, protocol, "\\#{char}", :classic)
                  end

                  # RE2/J rejects every escape it does not know
                  add(state, protocol, "\\#{char}", :consumer, rejected: true) unless CONSUMER_SAFE.include?(char)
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
              # @param place [String] what the report says about the place of the escape
              def check_property(scanner, char, protocol, state, place = "")
                add(
                  state,
                  protocol,
                  "\\#{char}#{place}",
                  :classic,
                  rejected: place.empty?
                )

                # Outside a bracket class the libc rejects every name, on both protocols
                return if place.empty?
                return unless (body = scanner.check(/\{\^?[a-zA-Z]+\}/))

                name = body.delete("{}^")

                # RE2/J reads the two-letter category codes and the script names the way Ruby
                # does. It rejects every other name Ruby accepts, and every name that does not
                # start with a capital letter
                return unless REJECTED_PROPERTIES.include?(name.upcase) || name.match?(/\A[a-z]/)

                add(state, protocol, "\\#{char}#{body}#{place}", :consumer, rejected: true)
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
              def check_class_escape(scanner, char, protocol, state)
                case char
                when "-"
                  # Only a `-` before the closing `]` stays a plain dash for glibc, anywhere else
                  # it opens a range starting at the backslash. A second `\-` before the `]` ends
                  # that range at once
                  return if scanner.match?(/(?:\\-)?\]/)

                  add(
                    state,
                    protocol,
                    "\\- in []",
                    :classic,
                    suggestion: "put - last in the class"
                  )
                when "p", "P"
                  check_property(scanner, char, protocol, state, " in []")
                when "h", "H", "b"
                  # Ruby reads `\h \H` as hex classes and `\b` as a backspace there, glibc as
                  # the letter, and RE2/J rejects all three
                  add(state, protocol, "\\#{char} in []", :classic)
                  add(state, protocol, "\\#{char} in []", :consumer, rejected: true)
                when /[1-7]/
                  # Ruby reads the octal escapes and the single digits as control characters
                  # and both libcs read the digits as themselves. RE2/J reads a multi-digit
                  # octal the way Ruby does and rejects a single digit
                  octal = scan_octal(scanner, char)

                  if octal
                    add(state, protocol, "\\#{octal} in []", :classic)
                  else
                    add(state, protocol, "\\#{char} in []", :classic)
                    add(state, protocol, "\\#{char} in []", :consumer, rejected: true)
                  end
                when "0"
                  # Ruby and RE2/J read `\0` as NUL and both libcs as the digit
                  add(state, protocol, "\\0 in []", :classic)
                when "e"
                  # Ruby reads the escape as the control character and both libcs as the letter
                  add(state, protocol, "\\e in []", :classic)
                  add(state, protocol, "\\e in []", :consumer, rejected: true)
                when *CLASS_SAFE_IN_CLASS
                  # Ruby reads these differently than the letter both libcs take there, while
                  # RE2/J reads them the way Ruby does
                  add(state, protocol, "\\#{char} in []", :classic)
                when /[a-z0-9]/i
                  # Ruby reads the other escapes as the letter itself and both libcs agree;
                  # RE2/J rejects them
                  add(state, protocol, "\\#{char} in []", :consumer, rejected: true)
                end
              end

              # Reports a POSIX class name glibc rejects: its GNU extensions and every negated
              # class. RE2/J and Ruby read all of them the same way
              #
              # @param posix [String] the class as written, e.g. `[:word:]`
              # @param protocol [Symbol] `:classic` or `:consumer`
              # @param state [Hash] scan state
              def check_posix_class(posix, protocol, state)
                name = posix.delete("[]:")

                return unless name.start_with?("^") || %w[word ascii].include?(name)

                add(state, protocol, posix, :classic, rejected: true)
              end

              # Reads what follows a `(?`
              #
              # @param scanner [StringScanner] scanner placed right after `(?`
              # @param protocol [Symbol] `:classic` or `:consumer`
              # @param state [Hash] scan state
              # @return [Boolean] does it open a group that a `)` closes later
              def check_group(scanner, protocol, state)
                if (op = scanner.scan(/[=!]|<=|<!|>/))
                  # glibc and RE2/J both reject look-arounds and atomic groups
                  add(state, protocol, "(?#{op}", :classic, :consumer, rejected: true)
                  return true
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
                    suggestion: "remove the comment"
                  )
                  scanner.scan(/(?:\\.|[^\\)])*\)/)
                  return false
                end

                if (op = scanner.scan(/[~(]/))
                  # An empty match and a conditional group: glibc and RE2/J both reject them
                  add(state, protocol, "(?#{op}", :classic, :consumer, rejected: true)
                  # The condition has a `)` of its own, which does not close the group
                  scanner.scan(/[^)]*\)/) if op == "("
                  return true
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
                    suggestion: "(...)"
                  )
                  return true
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
                    suggestion: "(...)"
                  )
                  return true
                end

                flags = scanner.scan(/[a-zA-Z-]+/)
                # `(?i)` only sets the flags and opens no group
                opened = scanner.scan(/[):]/) != ")"

                if flags
                  check_flags(flags, protocol, state)
                else
                  add(state, protocol, "(?:", :classic, rejected: true, suggestion: "(...)")
                end

                opened
              end

              # Reads the flags of an inline group
              #
              # @param flags [String] the flags as written, `-` included
              # @param protocol [Symbol] `:classic` or `:consumer`
              # @param state [Hash] scan state
              def check_flags(flags, protocol, state)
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
                    suggestion: "interpolate Regexp#source instead of the whole regexp"
                  )
                elsif (letters - CONSUMER_FLAGS).empty?
                  # RE2/J reads these flags the way Ruby does, glibc rejects the group
                  suggestion = "spell both cases, e.g. [Aa]" if enabled.include?("i")
                  add(state, protocol, reported, :classic, rejected: true, suggestion: suggestion)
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
                      suggestion: "spell both cases, e.g. [Aa]"
                    )
                  else
                    add(
                      state,
                      protocol,
                      reported,
                      :classic,
                      :consumer,
                      rejected: true,
                      suggestion: "remove the spaces and comments the flag adds"
                    )
                  end
                else
                  add(state, protocol, reported, :classic, :consumer, rejected: true)
                end
              end

              # Reads a repetition operator and the lazy or possessive marker after it
              #
              # @param items [Array<Item>] items of the current branch
              # @param repeat [String] the operator as written
              # @param scanner [StringScanner] scanner placed right after the operator
              # @param protocol [Symbol] `:classic` or `:consumer`
              # @param state [Hash] scan state
              def check_repeat(items, repeat, scanner, protocol, state)
                if repeat.start_with?("{,")
                  # RE2/J reads it as the text `{,n}`, glibc as `{0,n}` and musl rejects it
                  add(
                    state,
                    protocol,
                    repeat,
                    :consumer,
                    suggestion: repeat.sub("{,", "{0,")
                  )
                  if @musl
                    add(
                      state,
                      protocol,
                      repeat,
                      :classic,
                      rejected: true,
                      suggestion: repeat.sub("{,", "{0,")
                    )
                  end
                elsif (limits = repeat.match(/\A\{(\d+)(?:,(\d*))?\}/)) &&
                    [limits[1], limits[2]].compact.any? { |n| n.length > 1 && n.start_with?("0") }
                  # A limit with a leading zero: Ruby and both libcs read it as the repeat it
                  # spells, RE2/J reads the whole operator as text
                  clean = "{#{limits[1].to_i}"
                  clean += ",#{limits[2][/[1-9]\d*|0\z/]}" if limits[2]

                  add(
                    state,
                    protocol,
                    repeat,
                    :consumer,
                    suggestion: "#{clean}}"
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
                    rejected: true
                  )
                end

                exact = repeat[/\A\{(\d+)\}\z/, 1]
                item = repeat_last(items, repeat, mode, state[:findings], !exact.nil?)

                if mode == "+"
                  # RE2/J has no possessive quantifiers and rejects them, except that it reads
                  # `{,n}` as text. Both libcs read the marker as a plain repeat of the repeated
                  # atom. After `*` and `+` that changes nothing by itself, but it makes an
                  # optional atom repeat
                  if repeat == "?"
                    item.repeat_finding = state[:findings].size if item
                    add(state, protocol, "?+", :classic, suggestion: "?")
                    add(state, protocol, "?+", :consumer, rejected: true, suggestion: "?")
                  elsif repeat.start_with?("{")
                    # Ruby reads `x{n}+` as a repetition of a repetition, so the safe form
                    # keeps that shape instead of dropping the marker
                    safe = repeat.sub("{,", "{0,")
                    add(state, protocol, "#{repeat}+", :consumer, rejected: true, suggestion: "(x#{safe})+")
                  else
                    add(state, protocol, "#{repeat}+", :consumer, rejected: true, suggestion: repeat)
                  end
                elsif mode == "?" && exact
                  # Ruby and glibc read `x{n}?` as optional, RE2/J as exactly n
                  if exact.to_i >= 1
                    add(state, protocol, "#{repeat}?", :consumer, suggestion: "(x#{repeat})?")
                  end
                elsif mode == "?" && item && item.min >= 1
                  # Neither libc has lazy quantifiers: both read the `?` as a quantifier of its
                  # own, which makes the repetition optional. A stacked repeat leaves no simple
                  # safe form
                  item.repeat_finding = state[:findings].size
                  add(state, protocol, "#{repeat}?", :classic, suggestion: stacked ? nil : repeat)
                end

                return unless item

                item.stop = scanner.pos
                item.to = state[:findings].size
              end

              # Repeats the last item of the branch
              #
              # @param items [Array<Item>] items of the current branch
              # @param repeat [String] the operator as written
              # @param mode [String, nil] the lazy or possessive marker
              # @param findings [Array<Hash>] findings so far
              # @param exact [Boolean] is it a `{n}`
              # @return [Item, nil] the repeated item, nil when nothing stands before the repeat
              def repeat_last(items, repeat, mode, findings, exact)
                return if items.empty?

                item = repeated_item(items, findings)

                # Ruby reads `x{n}?` as `(x{n})?` and any `x{...}+` as `(x{...})+`
                if repeat.start_with?("{") && (mode == "+" || (mode == "?" && exact))
                  limit_item(item, repeat)
                  item = repeated_item(items, findings)
                  repeat = mode
                else
                  item.possessive = mode == "+"
                end

                limit_item(item, repeat)
                item
              end

              # Stores the limits of a repeat in the item it repeats
              #
              # @param item [Item] the item to change
              # @param repeat [String] the operator with no marker
              def limit_item(item, repeat)
                item.min, item.max =
                  case repeat
                  when "*" then [0, nil]
                  when "+" then [1, nil]
                  when "?" then [0, 1]
                  else
                    low, comma, high = repeat[1..-2].partition(",")
                    [low.to_i, comma.empty? ? low.to_i : (high.to_i unless high.empty?)]
                  end

                item.nullable ||= item.min.zero?
                item.absorber = item.max != 0 &&
                  ((item.any && item.max.nil?) || (item.absorber && item.min <= 1))
              end

              # Builds one finding for an option of the regexp
              #
              # @param reported [String] the syntax as the user wrote it
              # @param suggestion [String] a safe form or an instruction
              # @return [Hash] finding
              def finding(reported, suggestion)
                { syntax: reported, suggestion: suggestion, rejected: true }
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
              def add(state, protocol, reported, *protocols, suggestion: nil, rejected: false)
                # librdkafka compiles every subscription with the libc of the host before it sends
                # it, also under the `consumer` protocol, so what the libc rejects fails on both
                return unless protocols.include?(protocol) || (rejected && protocols.include?(:classic))

                state[:findings] << {
                  syntax: reported,
                  suggestion: suggestion || SUGGESTIONS[reported],
                  rejected: rejected
                }
              end
            end
          end
        end
      end
    end
  end
end
