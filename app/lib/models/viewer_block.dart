import 'package:freezed_annotation/freezed_annotation.dart';

part 'viewer_block.freezed.dart';
part 'viewer_block.g.dart';

/// The block of the signed-in user that covers the author of a record. The
/// server adds it as `viewer_block` to a record only for the user who blocked
/// its author.
@freezed
abstract class ViewerBlock with _$ViewerBlock {
  const factory ViewerBlock({required String id, required String created}) =
      _ViewerBlock;

  factory ViewerBlock.fromJson(Map<String, dynamic> json) =>
      _$ViewerBlockFromJson(json);
}
