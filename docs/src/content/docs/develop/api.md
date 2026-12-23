---
title: wanderer API
description: How to use wanderer's API
---

wanderer comes with a fully functional RESTful API out of the box. It largely follows the CRUD conventions implemented by the [PocketBase backend](https://pocketbase.io/docs/api-records/#crud-actions). All endpoints are available at `http://<wanderer_host>/api/v1`. The full technical API documentation can be found at `http://<wanderer_host>/docs/api/index.html` and is also provided in the [API Reference](/api-reference).

## Authentication
wanderer's API uses cookie-based authentication. To receive an auth cookie send a request to the `/auth/login` endpoint. The request must contain a JSON body in the following form:
```
{
    username: string,
    password: string
}
```
The cookie from the response can be sent in a subsequent request to authenticate it.
### Example
```bash
curl --header "Content-Type: application/json" --request POST \
--cookie-jar ./wanderer-credentials \
--data '{"username":"MyUser","password":"mysecretpassword"}' \
http://localhost:3000/api/v1/auth/login
```


## Upload trails
To create trails from GPX files, log in and send each file as the `file` field of a multipart request to `PUT /trail/upload`. The upload extracts track data but does not infer a difficulty.

To set a grade, send a single `difficulty` text field with exactly `easy`, `moderate`, or `difficult`. Omit it or send an empty string to create an ungraded trail (`difficulty` is `""` in the response). Other values, file parts for `difficulty`, and repeated `difficulty` fields return `400 Bad Request`. You can change the grade later via the [update endpoint](/api-reference/operations/apiv1trailid/post/).

### Example
```bash
curl --location --request PUT 'http://localhost:3000/api/v1/trail/upload' \
--cookie './wanderer-credentials' \
--form 'file=@my_trail.gpx' \
--form 'difficulty=moderate'
```


## Blocks
When you block a user, the server marks their records for you. Trails, lists, summit logs, comments and user profiles of a user you blocked carry a `viewer_block` field with your own block:
```json
{
    "id": "k3m9x2p0q7w1z5a",
    "created": "2026-12-22 10:15:00.000Z"
}
```
`id` is the id of the block. To unblock the user, send `DELETE /api/v1/block/{id}` with that id.

Only the user who blocked sees the field. For everyone else the key is not in the response at all; it is never `null`. The blocked user, other users and anonymous requests get exactly the same records as before the block.

A client does not need to keep its own list of blocked users to decide what to show. Check `viewer_block` on the record in front of you.

Records of a blocked user are left out of your lists, searches and feeds. To receive them anyway, send the actor id of the blocked user as the `show_blocked` query parameter. The records you then get still carry `viewer_block`. For a profile on another instance that you blocked, the profile's trails, lists, feed and statistics are empty and the other instance is not asked, unless `show_blocked` names that profile's actor id.
