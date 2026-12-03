using Azure.Storage.Blobs;
using Microsoft.AspNetCore.Mvc;
using Zuhid.Document.Models;

namespace Zuhid.Document.Container;

[ApiController]
[Route("[controller]")]
public class ContainerController(BlobServiceClient blobServiceClient) : ControllerBase
{
    [HttpGet]
    public async Task<List<string>> Get()
    {
        return await blobServiceClient.GetBlobContainersAsync()
            .Select(n => n.Name)
            .ToListAsync();
    }

    [HttpPost]
    public async Task<bool> Add([FromBody] ContainerModel model)
    {
        var response = await blobServiceClient.GetBlobContainerClient(model.Name).CreateIfNotExistsAsync();
        return response != null;
    }

    [HttpDelete]
    public async Task<bool> Delete([FromBody] ContainerModel model)
    {
        var response = await blobServiceClient.GetBlobContainerClient(model.Name).DeleteIfExistsAsync();
        return response.Value;
    }
}
