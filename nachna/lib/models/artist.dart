import 'package:json_annotation/json_annotation.dart';

part 'artist.g.dart';

@JsonSerializable()
class Artist {
  final String id;
  final String name;
  @JsonKey(name: 'image_url')
  final String? imageUrl;
  @JsonKey(name: 'instagram_link')
  final String instagramLink;
  @JsonKey(name: 'follower_count')
  final int? followerCount;

  Artist({
    required this.id,
    required this.name,
    this.imageUrl,
    required this.instagramLink,
    this.followerCount,
  });

  factory Artist.fromJson(Map<String, dynamic> json) => _$ArtistFromJson(json);
  Map<String, dynamic> toJson() => _$ArtistToJson(this);
} 