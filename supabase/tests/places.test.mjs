import test from 'node:test';import assert from 'node:assert/strict';
import {searchInput,searchPlaces,PlacesError} from '../functions/_shared/places.ts';
test('busca valida segmento/local e preserva token da paginação',()=>{
 assert.deepEqual(searchInput({segment:' Oficina ',location:' São Paulo ',pageToken:'next'}),{textQuery:'Oficina em São Paulo',pageToken:'next'});
 for(const v of [null,{}, {segment:'a',location:'SP'},{segment:'Oficina',location:4},{segment:'Oficina',location:'SP',pageToken:123}])assert.throws(()=>searchInput(v),PlacesError);
});
test('adaptador usa API oficial, máscara limitada e elimina URLs executáveis',async()=>{
 let called=false;const result=await searchPlaces(searchInput({segment:'Oficina',location:'SP'}),'test-key',async(url,options)=>{
 called=true;assert.equal(url,'https://places.googleapis.com/v1/places:searchText');assert.equal(options.headers['X-Goog-Api-Key'],'test-key');assert(!options.headers['X-Goog-FieldMask'].includes('*'));
 assert.equal(JSON.parse(options.body).pageSize,20);return new Response(JSON.stringify({nextPageToken:'next',places:[{id:'ChIJ_demo',displayName:{text:'Oficina'},websiteUri:'javascript:alert(1)',rating:4.5,attributions:[{provider:'Fonte',providerUri:'https://example.org'}]}]}));
 });assert(called);assert.equal(result.places[0].website,null);assert.equal(result.places[0].rating,4.5);assert.equal(result.nextPageToken,'next');assert.equal(result.places[0].attributions[0].provider,'Fonte');
});
test('erros do Google não expõem o corpo remoto nem a chave',async()=>{
 for(const [status,code] of [[429,'google_quota'],[403,'google_unavailable'],[500,'google_unavailable']])await assert.rejects(searchPlaces({textQuery:'x'},'test-key',async()=>new Response('secret-detail',{status})),e=>e.code===code&&!e.message.includes('secret-detail'));
 await assert.rejects(searchPlaces({textQuery:'x'},'test-key',async()=>new Response('{"places":{}}')),e=>e.code==='google_invalid_response');
});
