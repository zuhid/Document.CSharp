using Azure.Storage.Blobs;
using Microsoft.AspNetCore.Mvc;

namespace Zuhid.Document.Controllers;

[ApiController]
[Route("[controller]")]
public class DemoController(BlobServiceClient blobServiceClient) : ControllerBase
{
    [HttpGet]
    public async Task<List<string>> Get()
    {
        var containers = await blobServiceClient.GetBlobContainersAsync().ToListAsync();
        return [.. containers.Select(n => n.Name)];
    }
}
