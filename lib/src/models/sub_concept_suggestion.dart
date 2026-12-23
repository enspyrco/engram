import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:meta/meta.dart';

import 'concept.dart';

/// A single sub-concept entry within a split suggestion.
@immutable
class SubConceptEntry {
  const SubConceptEntry({required this.concept});

  final Concept concept;
}

/// Claude's suggestion for splitting a parent concept into sub-concepts.
@immutable
class SubConceptSuggestion {
  SubConceptSuggestion({List<SubConceptEntry> entries = const []})
    : entries = IList(entries);

  final IList<SubConceptEntry> entries;
}
