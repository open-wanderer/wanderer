package federation

import (
	pub "github.com/go-ap/activitypub"
)

// IsModerationActivity reports whether the activity must leave no trace in the
// log: a Block, a Flag, and an Undo of a Block. An Undo that names its object
// by address only can't be told apart from an Undo of a Block, so it counts
// as one.
func IsModerationActivity(activity pub.Activity) bool {
	switch activity.Type {
	case pub.BlockType, pub.FlagType:
		return true
	case pub.UndoType:
		if pub.IsIRI(activity.Object) {
			return true
		}
		return isEmbeddedBlock(activity.Object)
	}
	return false
}

// isEmbeddedBlock reports whether the item is a Block document.
func isEmbeddedBlock(item pub.Item) bool {
	block, ok := item.(*pub.Activity)
	return ok && block != nil && block.Type == pub.BlockType
}
