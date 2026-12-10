import { z } from "zod";

const BlockCreateSchema = z.object({
    blocked: z.string().length(15),
})

export { BlockCreateSchema };
