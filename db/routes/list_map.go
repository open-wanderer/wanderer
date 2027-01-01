package routes

import (
	"encoding/json"
	"errors"
	"slices"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
	"github.com/pocketbase/pocketbase/tools/search"
)

// West, south, east, north. West > east denotes an antimeridian crossing.
type listBounds [4]float64

func (b listBounds) valid() bool {
	return b[0] >= -180 && b[0] <= 180 && b[2] >= -180 && b[2] <= 180 &&
		b[1] >= -90 && b[3] <= 90 && b[1] <= b[3]
}

type listMapPoint struct {
	ID      string  `db:"id" json:"-"`
	Lat     float64 `db:"lat" json:"lat"`
	Lon     float64 `db:"lon" json:"lon"`
	HasLine bool    `db:"has_line" json:"hasLine"`
}

// Apply each collection's current list rule independently: a readable list
// can reference private trails. Only project fields needed by the map.
func listMapQuery(e *core.RequestEvent, name string, fields ...string) (*dbx.SelectQuery, error) {
	col, err := e.App.FindCachedCollectionByNameOrId(name)
	if err != nil {
		return nil, err
	}
	info, err := e.RequestInfo()
	if err != nil {
		return nil, err
	}
	q := e.App.RecordQuery(col).WithContext(e.Request.Context()).Select(fields...)
	if col.ListRule == nil {
		return nil, errors.New("collection is locked")
	}
	if *col.ListRule != "" && !info.HasSuperuserAuth() {
		resolver := core.NewRecordFieldResolver(e.App, col, info, true)
		expr, err := search.FilterData(*col.ListRule).BuildExpr(resolver)
		if err != nil {
			return nil, err
		}
		q.AndWhere(expr)
		if err := resolver.UpdateQuery(q); err != nil {
			return nil, err
		}
	}
	return q, nil
}

// A missing or invalid track rectangle falls back to its start marker.
const validRectangle = `(trails.min_lon >= -180 AND trails.max_lon <= 180 AND trails.min_lon <= trails.max_lon
	AND trails.min_lat >= -90 AND trails.max_lat <= 90 AND trails.min_lat <= trails.max_lat
	AND (trails.min_lon != 0 OR trails.max_lon != 0 OR trails.min_lat != 0 OR trails.max_lat != 0))`
const validMarker = `(trails.lon BETWEEN -180 AND 180 AND trails.lat BETWEEN -90 AND 90
	AND (trails.lon != 0 OR trails.lat != 0))`

func listMapCandidates(e *core.RequestEvent, area *listBounds) error {
	lists, err := listMapQuery(e, "lists", "lists.id")
	if err != nil {
		return err
	}
	trails, err := listMapQuery(e, "trails", "trails.id")
	if err != nil {
		return err
	}
	var bounds *listBounds
	if area != nil {
		// Stop at the first readable member intersecting the viewport.
		op := " AND "
		if area[0] > area[2] {
			op = " OR "
		}
		trails.AndWhere(dbx.NewExp(`CASE WHEN `+validRectangle+` THEN
			trails.max_lat >= {:s} AND trails.min_lat <= {:n} AND (trails.max_lon >= {:w}`+op+`trails.min_lon <= {:e})
			ELSE `+validMarker+` AND trails.lat BETWEEN {:s} AND {:n} AND (trails.lon >= {:w}`+op+`trails.lon <= {:e}) END`,
			dbx.Params{"w": area[0], "s": area[1], "e": area[2], "n": area[3]}))
		match := trails.Build()
		lists.AndWhere(dbx.NewExp(`EXISTS (SELECT 1 FROM json_each(lists.trails) member
			WHERE member.value IN (`+match.SQL()+`))`, match.Params()))
	} else {
		// Initial fit includes all readable list trails, even beyond the ranking limit.
		refs := lists.Select("lists.trails").Build()
		// Resolve IDs via the primary-key index, then read the rows in storage order.
		trails.AndWhere(dbx.NewExp(`trails.rowid IN (SELECT t.rowid FROM (`+refs.SQL()+`) accessible,
			json_each(accessible.trails) member JOIN trails t ON t.id = member.value)`, refs.Params()))
		trails.AndWhere(dbx.NewExp("(" + validRectangle + " OR " + validMarker + ")"))
		trails.Select("MIN(CASE WHEN "+validRectangle+" THEN trails.min_lon ELSE trails.lon END)",
			"MIN(CASE WHEN "+validRectangle+" THEN trails.min_lat ELSE trails.lat END)",
			"MAX(CASE WHEN "+validRectangle+" THEN trails.max_lon ELSE trails.lon END)",
			"MAX(CASE WHEN "+validRectangle+" THEN trails.max_lat ELSE trails.lat END)")
		var w, s, east, n *float64
		if err := trails.Row(&w, &s, &east, &n); err != nil {
			return err
		}
		if w != nil {
			bounds = &listBounds{*w, *s, *east, *n}
		}
		lists.Select("lists.id")
	}
	ids := []string{}
	if err := lists.Column(&ids); err != nil {
		return err
	}
	return e.JSON(200, map[string]any{"bounds": bounds, "ids": ids})
}

func listMapMemberships(e *core.RequestEvent, ranked []string) (map[string][]string, []string, error) {
	q, err := listMapQuery(e, "lists", "lists.id", "lists.trails")
	if err != nil {
		return nil, nil, err
	}
	data, err := json.Marshal(ranked)
	if err != nil {
		return nil, nil, err
	}
	q.AndWhere(dbx.NewExp("lists.id IN (SELECT value FROM json_each({:ranked}))", dbx.Params{"ranked": string(data)}))
	var rows []struct {
		ID     string `db:"id"`
		Trails string `db:"trails"`
	}
	if err := q.All(&rows); err != nil {
		return nil, nil, err
	}
	lists := map[string][]string{}
	unique := map[string]bool{}
	var ids []string
	for _, row := range rows {
		var refs []string
		if row.Trails != "" {
			if err := json.Unmarshal([]byte(row.Trails), &refs); err != nil {
				return nil, nil, err
			}
		}
		lists[row.ID] = refs
		for _, id := range refs {
			if !unique[id] {
				unique[id] = true
				ids = append(ids, id)
			}
		}
	}
	return lists, ids, nil
}

func listMapPoints(e *core.RequestEvent, ids []string) (map[string]listMapPoint, error) {
	points := map[string]listMapPoint{}
	for chunk := range slices.Chunk(ids, 1000) {
		q, err := listMapQuery(e, "trails", "trails.id", "trails.lat", "trails.lon",
			`(trails.polyline != '') AS has_line`)
		if err != nil {
			return nil, err
		}
		data, err := json.Marshal(chunk)
		if err != nil {
			return nil, err
		}
		var part []listMapPoint
		q.AndWhere(dbx.NewExp("trails.id IN (SELECT value FROM json_each({:ids}))", dbx.Params{"ids": string(data)}))
		if err := q.All(&part); err != nil {
			return nil, err
		}
		for _, point := range part {
			points[point.ID] = point
		}
	}
	return points, nil
}

// ListMap finds candidates or projects the readable members of ranked lists.
func ListMap(e *core.RequestEvent) error {
	var body struct {
		Bounds []*float64 `json:"bounds"`
		IDs    []string   `json:"ids"`
	}
	if err := e.BindBody(&body); err != nil {
		return e.BadRequestError("Invalid bounds", err)
	}
	e.Response.Header().Set("Cache-Control", "private, no-store")
	if body.IDs != nil {
		if body.Bounds != nil || len(body.IDs) > 1000 {
			return e.BadRequestError("Invalid list selection", nil)
		}
		return listMapProjection(e, body.IDs)
	}
	var viewport *listBounds
	if body.Bounds != nil {
		if len(body.Bounds) != 4 {
			return e.BadRequestError("Invalid bounds", nil)
		}
		viewport = &listBounds{}
		for i, v := range body.Bounds {
			if v == nil {
				return e.BadRequestError("Invalid bounds", nil)
			}
			viewport[i] = *v
		}
		if !viewport.valid() {
			return e.BadRequestError("Invalid bounds", nil)
		}
	}
	return listMapCandidates(e, viewport)
}

func listMapProjection(e *core.RequestEvent, ranked []string) error {
	lists, ids, err := listMapMemberships(e, ranked)
	if err != nil {
		return e.InternalServerError("Could not load list memberships", err)
	}
	points, err := listMapPoints(e, ids)
	if err != nil {
		return e.InternalServerError("Could not load list trails", err)
	}
	for id, refs := range lists {
		filtered := []string{}
		for _, ref := range refs {
			if _, ok := points[ref]; ok {
				filtered = append(filtered, ref)
			}
		}
		lists[id] = filtered
	}
	return e.JSON(200, map[string]any{"lists": lists, "points": points})
}
