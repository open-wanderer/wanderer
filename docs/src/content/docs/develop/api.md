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

## Photo file caching

Only successful photo file responses and their redirects use
`Cache-Control: private, max-age=3600`; error responses use `no-store` and are not cached.
A viewer who already loaded a photo may see their browser’s cached copy for up to
one hour after access is revoked. New requests check access immediately; shared
caches never store these responses. Error responses never use the photo cache policy.
