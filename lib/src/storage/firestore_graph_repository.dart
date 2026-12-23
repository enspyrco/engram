import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/concept.dart';
import '../models/document_metadata.dart';
import '../models/knowledge_graph.dart';
import '../models/relationship.dart';

/// Read-only loader for the legacy Firestore subcollection graph layout:
///
/// ```
/// users/{userId}/data/graph/
///   ├─ concepts/          (one doc per concept)
///   ├─ relationships/     (one doc per relationship)
///   └─ documents/         (one doc per ingested document)
/// ```
///
/// Card state in the layout's retired card subcollection is not read: no
/// card state carries over to concept schedules.
///
/// Used only by [seedFromFirestoreIfNeeded] for one-time migration of
/// pre-CRDT users to the local Drift database. All writes now go through
/// [DriftGraphRepository] and are synced via the CRDT sync_log transport.
class FirestoreGraphLoader {
  FirestoreGraphLoader({
    required FirebaseFirestore firestore,
    required String userId,
  }) : _firestore = firestore,
       _userId = userId;

  final FirebaseFirestore _firestore;
  final String _userId;

  DocumentReference get _graphDoc => _firestore
      .collection('users')
      .doc(_userId)
      .collection('data')
      .doc('graph');

  CollectionReference get _concepts => _graphDoc.collection('concepts');
  CollectionReference get _relationships =>
      _graphDoc.collection('relationships');
  CollectionReference get _documents => _graphDoc.collection('documents');

  /// Loads the full knowledge graph from legacy Firestore subcollections.
  Future<KnowledgeGraph> load() async {
    final results = await Future.wait([
      _concepts.get(),
      _relationships.get(),
      _documents.get(),
    ]);

    final concepts =
        results[0].docs
            .map((d) => Concept.fromJson(d.data()! as Map<String, dynamic>))
            .toList();
    final relationships =
        results[1].docs
            .map(
              (d) => Relationship.fromJson(d.data()! as Map<String, dynamic>),
            )
            .toList();
    final documentMetadata =
        results[2].docs
            .map(
              (d) =>
                  DocumentMetadata.fromJson(d.data()! as Map<String, dynamic>),
            )
            .toList();

    return KnowledgeGraph(
      concepts: concepts,
      relationships: relationships,
      documentMetadata: documentMetadata,
    );
  }
}
