-- Requested repair: the zero-cost AT-402B series equipment shown for 15AG
-- must also be linked to 34AG in the same model year. No optional, paid item,
-- deleted model or different aircraft family is copied. Existing links remain.
-- The CLI uses a temporary database login without an HTTP JWT. Supply the
-- service context only for this maintenance block, then restore prior claims.
DO $backfill$
DECLARE
  previous_claims text := current_setting('request.jwt.claims', true);
BEGIN
PERFORM set_config('request.jwt.claims',
  (coalesce(nullif(previous_claims, ''), '{}')::jsonb ||
    jsonb_build_object('role', 'service_role'))::text, true);
INSERT INTO public.aircraft_item_links(aircraft_item_id, aircraft_id)
SELECT DISTINCT item.id, target.id
FROM public.aircrafts target
JOIN public.aircrafts reference
  ON btrim(reference.aircraft_year) IS NOT DISTINCT FROM btrim(target.aircraft_year)
JOIN public.aircraft_item_links reference_link ON reference_link.aircraft_id = reference.id
JOIN public.aircraft_items item ON item.id = reference_link.aircraft_item_id
WHERE regexp_replace(upper(target.aircraft_model), '[^A-Z0-9]', '', 'g') ~ '^(AIRTRACTOR)?AT402B?(AG34|34AG)$'
  AND regexp_replace(upper(reference.aircraft_model), '[^A-Z0-9]', '', 'g') ~ '^(AIRTRACTOR)?AT402B?(AG15|15AG)$'
  AND NOT coalesce(target.deleted, false) AND NOT coalesce(reference.deleted, false)
  AND coalesce(target.active, true) AND coalesce(reference.active, true)
  AND item.item_type = 'series' AND item.active
  AND NOT coalesce(item.deleted, false) AND coalesce(item.price, 0) = 0
ON CONFLICT (aircraft_item_id, aircraft_id) DO NOTHING;
PERFORM set_config('request.jwt.claims', coalesce(previous_claims, ''), true);
END;
$backfill$;

-- Retain the complete existing response/discount calculation. Legacy NULL
-- deletion flags do not silently hide active series equipment in the PDF.
CREATE OR REPLACE FUNCTION public.get_proposal_details(p_proposal_id uuid)
 RETURNS TABLE(proposal json, proposal_lead json, proposal_company json, proposal_address json, proposal_aircraft json, proposal_series_items json, proposal_optional_items json)
 LANGUAGE plpgsql
AS $function$BEGIN
    RETURN QUERY
    WITH ordered_optional_items AS (
        SELECT
            pi.id,
            pi.proposal_id,
            pi.aircraft_item_id,
            pi.created_at,
            coalesce(ai2.id, pi.id) AS item_id,
            coalesce(pi.quantity, ai2.qty) as qty,
            round(coalesce(pi.unit_price, ai2.price)::numeric * (1 - pi.discount_percent / 100), 2) as price,
            coalesce(pi.unit_price, ai2.price) as unit_price,
            pi.discount_percent,
            ai2.category_id,
            coalesce(pi.manual_name, ai2.item_name) as item_name,
            coalesce(cat2.category_name, 'Itens personalizados') as category_name
        FROM
            public.proposal_item pi
        LEFT JOIN
            public.aircraft_items ai2 ON ai2.id = pi.aircraft_item_id
        LEFT JOIN
            public.category cat2 ON cat2.id = ai2.category_id
        WHERE
            pi.proposal_id = p_proposal_id
            AND (pi.aircraft_item_id is null OR ai2.item_type = 'optional')
        ORDER BY
            cat2.category_name
    )
    SELECT
        -- Proposal
        json_build_object(
            'id', p.id,
            'lead_id', p.lead_id,
            'aircraft_id', p."aircraft_id",
            'fullprice', p.fullprice,
            'created_at', p.created_at,
            'created_by', p.created_by,
            'id_ref', p.id_ref,
            'is_contract', p.is_contract,
            'delivery_date', (select unit.delivery_date from public.available_aircrafts unit
                where unit.id = p.available_aircraft_id)
        ) AS proposal,
        -- Lead
        json_build_object(
            'id', l.id,
            'fullname', COALESCE(l.name || ' ' || COALESCE(l.last_name, ''), 'Não cadastrado'),
            'email', COALESCE(l.email, 'Não cadastrado'),
            'phone', COALESCE(l.phone, 'Não cadastrado')
        ) AS proposal_lead,
        -- Company
        json_build_object(
            'id', COALESCE(c.id::text, 'Não cadastrado'),
            'company_name', COALESCE(c.company_name, 'Não cadastrado'),
            'cnpj', COALESCE(c.cnpj, 'Não cadastrado'),
            'phone', COALESCE(c.phone, 'Não cadastrado'),
            'cpf', COALESCE(c.cpf, 'Não cadastrado'),
            'type_doc', COALESCE(c.type_doc, '0')
        ) AS proposal_company,
        -- Address
        json_build_object(
            'id', COALESCE(a.id::text, 'Não cadastrado'),
            'zipcode', COALESCE(a.zipcode, 'Não cadastrado'),
            'street', COALESCE(a.street, 'Não cadastrado'),
            'number', COALESCE(a.number, 'Não cadastrado'),
            'neighborhood', COALESCE(a.neighborhood, 'Não cadastrado'),
            'city', COALESCE(a.city, 'Não cadastrado'),
            'state', COALESCE(a.state, 'Não cadastrado'),
            'complement', COALESCE(NULLIF(a.complement, ''), 'Não cadastrado')
        ) AS proposal_address,
        -- Aircraft
        json_build_object(
            'aircraft_photo_url', COALESCE(air.aircraft_photo_url, 'Não cadastrado'),
            'aircraft_model', COALESCE(air.aircraft_model, 'Não cadastrado'),
            'aircraft_year', COALESCE(air.aircraft_year, 'Não cadastrado'),
            'aircraft_description', COALESCE(air.aircraft_description, 'Não cadastrado'),
            'hopper', COALESCE(air.hopper, 0)
        ) AS proposal_aircraft,
        -- Series Items: SÓ os itens vinculados ao avião da proposta
        COALESCE(
            json_agg(
                json_build_object(
                    'item_name', ai.item_name,
                    'item_type', ai.item_type,
                    'qty', ai.qty,
                    'price', ai.price,
                    'category_id', ai.category_id,
                    'category_name', (SELECT cat.category_name FROM public.category cat WHERE cat.id = ai.category_id)
                )
                ORDER BY ai.item_name, ai.id
            ) FILTER (WHERE ai.item_type = 'series' AND ai.active = true AND NOT COALESCE(ai.deleted, false)),
            '[]'
        ) AS proposal_series_items,
        -- Optional Items (ordenados por category_name)
        COALESCE(
            (SELECT json_agg(
                json_build_object(
                    'id', oi.id,
                    'proposal_id', oi.proposal_id,
                    'aircraft_item_id', oi.aircraft_item_id,
                    'unit_price', oi.unit_price,
                    'discount_percent', oi.discount_percent,
                    'created_at', oi.created_at,
                    'item', json_build_object(
                        'id', oi.item_id,
                        'qty', oi.qty,
                        'price', oi.price,
                        'category_id', oi.category_id,
                        'item_name', oi.item_name,
                        'category_name', oi.category_name
                    )
                )
            ) FROM ordered_optional_items oi),
            '[]'
        ) AS proposal_optional_items
    FROM
        public.proposal p
    LEFT JOIN
        public.leads l ON l.id = p.lead_id
    LEFT JOIN
        public.company c ON c.lead_id = p.lead_id
    LEFT JOIN
        public.address a ON a.company_id = c.id
    LEFT JOIN
        public.users u ON u.id = p.created_by
    LEFT JOIN
        public.aircrafts air ON air.id = p."aircraft_id"
    LEFT JOIN
        public.aircraft_item_links ail ON ail.aircraft_id = p."aircraft_id"
    LEFT JOIN
        public.aircraft_items ai ON ai.id = ail.aircraft_item_id AND ai.item_type = 'series'
    WHERE
        p.id = p_proposal_id
    GROUP BY
        p.id, p.lead_id, p."aircraft_id", p.fullprice, p.created_at, p.created_by, p.id_ref, l.id,
        l.name, l.last_name, l.email, l.phone,
        c.id, c.company_name, c.cnpj, c.phone,
        a.id, a.zipcode, a.street, a.number, a.neighborhood, a.city, a.state, a.complement,
        u.fullname,
        air.aircraft_photo_url, air.aircraft_model, air.aircraft_year, air.aircraft_description, air.hopper;

    IF NOT FOUND THEN
        RETURN QUERY
        SELECT
            '{"id": "Não cadastrado", "lead_id": "Não cadastrado", "aircraft_id": "Não cadastrado", "fullprice": 0, "created_at": "Não cadastrado", "created_by": "Não cadastrado", "id_ref": "Não cadastrado"}'::json AS proposal,
            '{"fullname": "Não cadastrado", "email": "Não cadastrado", "phone": "Não cadastrado"}'::json AS proposal_lead,
            '{"id": "Não cadastrado", "company_name": "Não cadastrado", "cnpj": "Não cadastrado", "phone": "Não cadastrado"}'::json AS proposal_company,
            '{"id": "Não cadastrado", "zipcode": "Não cadastrado", "street": "Não cadastrado", "number": "Não cadastrado", "neighborhood": "Não cadastrado", "city": "Não cadastrado", "state": "Não cadastrado", "complement": "Não cadastrado"}'::json AS proposal_address,
            '{"aircraft_photo_url": "Não cadastrado", "aircraft_model": "Não cadastrado", "aircraft_year": "Não cadastrado", "aircraft_description": "Não cadastrado", "hopper": 0}'::json AS aircraft,
            '[]'::json AS proposal_series_items,
            '[]'::json AS proposal_optional_items;
    END IF;
END;$function$;
